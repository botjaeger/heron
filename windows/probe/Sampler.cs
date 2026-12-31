using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Heron.Probe;

/// One function for each reading. Each returns null (or an empty list) when Windows gives no answer.
/// Doc pages are under https://learn.microsoft.com/en-us/windows/win32/
static unsafe class Sampler
{
    // api/processthreadsapi/nf-processthreadsapi-getsystemtimes
    public static (ulong Idle, ulong Kernel, ulong User)? CpuTimes() =>
        Native.GetSystemTimes(out var idle, out var kernel, out var user) ? (idle, kernel, user) : null;

    /// api/sysinfoapi/nf-sysinfoapi-getsystemfirmwaretable
    static byte[] Firmware()
    {
        var size = Native.GetSystemFirmwareTable(Native.RawSmbios, 0, null, 0);
        if (size == 0) return [];
        var table = new byte[size];
        fixed (byte* buffer = table)
        {
            var written = Native.GetSystemFirmwareTable(Native.RawSmbios, 0, buffer, size);
            return written == 0 || written > size ? [] : table[..(int)written];
        }
    }

    /// The name is the field that Win32_Processor.Name comes from: cimwin32prov/win32-processor
    public static string? CpuName() => ProbeMath.CpuName(Firmware());

    /// The field that Win32_Processor.NumberOfCores comes from.
    public static int? CpuCores() => ProbeMath.CpuCores(Firmware());

    /// The fields that Win32_PhysicalMemory comes from: cimwin32prov/win32-physicalmemory
    public static IReadOnlyList<MemoryModule> MemoryModules() => ProbeMath.MemoryModules(Firmware());

    /// api/dxgi/nf-dxgi-idxgifactory1-enumadapters1 and api/dxgi/nf-dxgi-idxgiadapter1-getdesc1
    /// DXGI is a COM interface. The numbers are the places of the methods in dxgi.h.
    public static IReadOnlyList<GpuAdapter>? GpuAdapters()
    {
        const int release = 2, getDesc1 = 10, enumAdapters1 = 12;
        const uint softwareFlag = 2; // DXGI_ADAPTER_FLAG_SOFTWARE
        var factoryId = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); // IDXGIFactory1
        if (Native.CreateDXGIFactory1(factoryId, out var factory) < 0 || factory == 0) return null;
        var adapters = new List<GpuAdapter>();
        try
        {
            for (uint i = 0; i < 64; i++)
            {
                nint adapter;
                if (((delegate* unmanaged[Stdcall]<nint, uint, nint*, int>)Method(factory, enumAdapters1))(factory, i, &adapter) < 0) break;
                try
                {
                    AdapterDescription d;
                    if (((delegate* unmanaged[Stdcall]<nint, AdapterDescription*, int>)Method(adapter, getDesc1))(adapter, &d) < 0) continue;
                    adapters.Add(new(
                        (ulong)(uint)d.LuidHigh << 32 | d.LuidLow, Text(d.Description, 128), d.DedicatedVideoMemory, (d.Flags & softwareFlag) != 0));
                }
                finally { ((delegate* unmanaged[Stdcall]<nint, uint>)Method(adapter, release))(adapter); }
            }
        }
        finally { ((delegate* unmanaged[Stdcall]<nint, uint>)Method(factory, release))(factory); }
        return adapters;
    }

    static nint Method(nint instance, int index) => (*(nint**)instance)[index];

    static string Text(char* text, int size)
    {
        var span = new ReadOnlySpan<char>(text, size);
        var end = span.IndexOf('\0');
        return new string(end < 0 ? span : span[..end]);
    }

    // api/psapi/ns-psapi-performance_information. The values are pages.
    static PerformanceInformation? Performance()
    {
        PerformanceInformation info = default;
        info.Size = (uint)sizeof(PerformanceInformation);
        return Native.GetPerformanceInfo(&info, info.Size) && info.PageSize > 0 ? info : null;
    }

    public static (ulong Total, ulong Used)? Memory() =>
        Performance() is { PhysicalTotal: > 0 } p && p.PhysicalAvailable <= p.PhysicalTotal
            ? ((ulong)p.PhysicalTotal * p.PageSize, (ulong)(p.PhysicalTotal - p.PhysicalAvailable) * p.PageSize) : null;

    /// GlobalMemoryStatusEx gives the limit of this process when that is smaller, so it is not used here:
    /// api/sysinfoapi/ns-sysinfoapi-memorystatusex
    public static (ulong Used, ulong Limit)? Commit() =>
        Performance() is { CommitLimit: > 0 } p ? ((ulong)p.CommitTotal * p.PageSize, (ulong)p.CommitLimit * p.PageSize) : null;

    /// Fixed drives with a letter. The two sizes are both the ones for this user, so they agree under a disk quota.
    /// api/fileapi/nf-fileapi-getdiskfreespaceexw
    public static IReadOnlyList<Volume> Volumes()
    {
        var volumes = new List<Volume>();
        var letters = Native.GetLogicalDrives();
        var label = stackalloc char[261]; // MAX_PATH + 1
        for (var i = 0; i < 26; i++)
        {
            var root = $@"{(char)('A' + i)}:\";
            if ((letters & 1u << i) == 0 || Native.GetDriveType(root) != Native.DriveFixed) continue;
            // A drive that cannot be read (a locked one, for example) fails here and is left out.
            if (!Native.GetDiskFreeSpaceEx(root, out var free, out var total, out _)) continue;
            var named = Native.GetVolumeInformation(root, label, 261, null, null, null, null, 0);
            if (ProbeMath.MakeVolume(root, named ? Text(label, 261) : null, total, free) is { } volume) volumes.Add(volume);
        }
        return volumes;
    }

    /// The disk that a drive letter is on. The drive is opened with no access at all: that is enough to ask what it is,
    /// and it needs no administrator rights.
    /// api/winioctl/ni-winioctl-ioctl_storage_query_property and api/winioctl/ns-winioctl-storage_device_descriptor
    public static DriveModel? Drive(string letter)
    {
        const uint queryProperty = 0x2D1400; // IOCTL_STORAGE_QUERY_PROPERTY
        const int device = 0, seekPenalty = 7; // StorageDeviceProperty, StorageDeviceSeekPenaltyProperty
        var drive = Native.CreateFile($@"\\.\{letter}", 0, Native.ShareReadWrite, 0, Native.OpenExisting, 0, 0);
        if (drive == Native.InvalidHandle) return null;
        try
        {
            // STORAGE_PROPERTY_QUERY: the property, the kind of query (0 is the standard one), one more byte.
            var query = stackalloc int[3] { device, 0, 0 };
            var answer = new byte[1024];
            uint size;
            fixed (byte* buffer = answer)
                if (!Native.DeviceIoControl(drive, queryProperty, query, 12, buffer, (uint)answer.Length, out size, 0)) return null;
            query[0] = seekPenalty;
            // DEVICE_SEEK_PENALTY_DESCRIPTOR: version, size, then one byte.
            var seek = stackalloc byte[12];
            bool? seeks = Native.DeviceIoControl(drive, queryProperty, query, 12, seek, 12, out var got, 0) && got >= 9 ? seek[8] != 0 : null;
            return ProbeMath.Drive(answer.AsSpan(0, (int)Math.Min(size, (uint)answer.Length)), seeks);
        }
        finally { Native.CloseHandle(drive); }
    }

    /// The interface with the best route to the internet. The call asks for a route; it sends nothing.
    /// api/iphlpapi/nf-iphlpapi-getbestinterfaceex
    public static uint? ActiveInterface()
    {
        // sockaddr_in: family 2, port, address. sockaddr_in6: family 23, port, flow, address, scope.
        // The addresses are a public DNS server. Any public address gives the same route.
        ReadOnlySpan<byte> v4 = [2, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0];
        ReadOnlySpan<byte> v6 =
        [
            23, 0, 0, 0, 0, 0, 0, 0,
            0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11,
            0, 0, 0, 0,
        ];
        uint index;
        fixed (byte* a = v4) if (Native.GetBestInterfaceEx(a, out index) == 0) return index;
        fixed (byte* a = v6) return Native.GetBestInterfaceEx(a, out index) == 0 ? index : null;
    }

    /// api/netioapi/nf-netioapi-getifentry2
    public static (string Name, string? Adapter, ulong In, ulong Out)? Interface(uint? index)
    {
        const uint up = 1, loopback = 24; // IfOperStatusUp, IF_TYPE_SOFTWARE_LOOPBACK
        if (index is not { } i) return null;
        InterfaceRow row = default;
        row.Index = i;
        if (Native.GetIfEntry2(&row) != 0 || row.OperStatus != up || row.Type == loopback) return null;
        string name = Text(row.Alias, 257), adapter = Text(row.Description, 257);
        if (name.Length == 0) (name, adapter) = (adapter, "");
        return name.Length == 0 ? null : (name, adapter.Length == 0 ? null : adapter, row.InOctets, row.OutOctets);
    }

    // api/winbase/ns-winbase-system_power_status
    public static BatteryState? Battery() => Native.GetSystemPowerStatus(out var s)
        ? ProbeMath.Battery(s.ACLineStatus, s.BatteryFlag, s.BatteryLifePercent, s.BatteryLifeTime) : null;

    /// power/enumerating-battery-devices and power/ioctl-battery-query-information
    /// Microsoft's sample opens the battery for writing too. The probe asks for read access only.
    public static IReadOnlyList<BatteryCapacity> BatteryCapacities()
    {
        const uint queryTag = 0x294040, queryInformation = 0x294044; // IOCTL_BATTERY_QUERY_TAG, IOCTL_BATTERY_QUERY_INFORMATION
        var batteryClass = new Guid("72631e54-78a4-11d0-bcf7-00aa00b7b32a"); // GUID_DEVCLASS_BATTERY
        var found = new List<BatteryCapacity>();
        var devices = Native.SetupDiGetClassDevs(batteryClass, 0, 0, Native.PresentInterfaces);
        if (devices == Native.InvalidHandle) return found;
        try
        {
            for (uint i = 0; i < 100; i++)
            {
                var data = new DeviceInterfaceData { Size = (uint)sizeof(DeviceInterfaceData) };
                if (!Native.SetupDiEnumDeviceInterfaces(devices, 0, batteryClass, i, ref data)) break;
                if (DevicePath(devices, data) is not { } path) continue;
                var battery = Native.CreateFile(path, Native.GenericRead, Native.ShareReadWrite, 0, Native.OpenExisting, 0, 0);
                if (battery == Native.InvalidHandle) continue;
                try
                {
                    uint wait = 0;
                    BatteryQuery query = default;
                    if (!Native.DeviceIoControl(battery, queryTag, &wait, sizeof(uint), &query.Tag, sizeof(uint), out _, 0) || query.Tag == 0) continue;
                    BatteryInformation info;
                    if (Native.DeviceIoControl(
                            battery, queryInformation, &query, (uint)sizeof(BatteryQuery), &info, (uint)sizeof(BatteryInformation), out var size, 0)
                        && size >= sizeof(BatteryInformation)
                        && ProbeMath.Capacity(info.Capabilities, info.FullChargedCapacity, info.DesignedCapacity) is { } capacity)
                        found.Add(capacity);
                }
                finally { Native.CloseHandle(battery); }
            }
        }
        finally { Native.SetupDiDestroyDeviceInfoList(devices); }
        return found;
    }

    /// api/setupapi/nf-setupapi-setupdigetdeviceinterfacedetailw
    static string? DevicePath(nint devices, in DeviceInterfaceData data)
    {
        const int pathOffset = 4;
        Native.SetupDiGetDeviceInterfaceDetail(devices, data, null, 0, out var size, 0);
        if (size <= pathOffset) return null;
        var detail = new byte[size];
        fixed (byte* buffer = detail)
        {
            // The size of the fixed part of the structure: 8 on 64-bit Windows.
            *(uint*)buffer = 8;
            return Native.SetupDiGetDeviceInterfaceDetail(devices, data, buffer, size, out _, 0)
                ? Text((char*)(buffer + pathOffset), (int)(size - pathOffset) / 2) : null;
        }
    }

    // api/sysinfoapi/nf-sysinfoapi-gettickcount64
    public static TimeSpan? Uptime() => TimeSpan.FromMilliseconds(Native.GetTickCount64());

    /// api/tlhelp32/ns-tlhelp32-processentry32w
    public static Dictionary<uint, string>? ProcessFileNames()
    {
        var snapshot = Native.CreateToolhelp32Snapshot(Native.SnapProcess, 0);
        if (snapshot == Native.InvalidHandle) return null;
        try
        {
            var names = new Dictionary<uint, string>();
            ProcessEntry entry = default;
            entry.Size = (uint)sizeof(ProcessEntry);
            for (var more = Native.Process32First(snapshot, &entry); more; more = Native.Process32Next(snapshot, &entry))
                names[entry.ProcessId] = Text(entry.ExeFile, 260);
            return names;
        }
        finally { Native.CloseHandle(snapshot); }
    }

    /// The name its maker gave a program: the "File description" of its file.
    /// Windows can refuse the file of a system process; its row then keeps the file name.
    /// api/winbase/nf-winbase-queryfullprocessimagenamew
    public static Dictionary<string, string> ProgramNames(IEnumerable<ProcessGroup> groups)
    {
        var names = new Dictionary<string, string>();
        var path = stackalloc char[1024];
        foreach (var group in groups)
        {
            var process = Native.OpenProcess(Native.QueryLimitedInformation, false, group.LargestPid);
            if (process == 0) continue;
            try
            {
                uint size = 1024;
                if (!Native.QueryFullProcessImageName(process, 0, path, ref size)) continue;
                var description = FileVersionInfo.GetVersionInfo(new string(path, 0, (int)size)).FileDescription?.Trim();
                if (!string.IsNullOrEmpty(description)) names[group.Name] = description;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or ExternalException or ArgumentException) { }
            finally { Native.CloseHandle(process); }
        }
        return names;
    }
}
