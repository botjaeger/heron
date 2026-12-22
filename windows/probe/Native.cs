using System.Runtime.InteropServices;

namespace Heron.Probe;

/// The Windows calls. All are documented user-mode functions that only read. None needs administrator rights.
/// Each line names its page under https://learn.microsoft.com/en-us/windows/win32/api/
static unsafe partial class Native
{
    // processthreadsapi/nf-processthreadsapi-getsystemtimes
    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

    // winbase/nf-winbase-getactiveprocessorcount
    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial uint GetActiveProcessorCount(ushort group);
    public const ushort AllProcessorGroups = 0xFFFF;

    // sysinfoapi/nf-sysinfoapi-getsystemfirmwaretable
    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial uint GetSystemFirmwareTable(uint provider, uint table, byte* buffer, uint size);
    public const uint RawSmbios = 0x52534D42; // 'RSMB'

    // psapi/nf-psapi-getperformanceinfo
    [LibraryImport("psapi.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetPerformanceInfo(PerformanceInformation* info, uint size);

    // sysinfoapi/nf-sysinfoapi-gettickcount64
    [LibraryImport("kernel32.dll")]
    public static partial ulong GetTickCount64();

    // fileapi/nf-fileapi-getlogicaldrives
    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial uint GetLogicalDrives();

    // fileapi/nf-fileapi-getdrivetypew
    [LibraryImport("kernel32.dll", EntryPoint = "GetDriveTypeW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial uint GetDriveType(string root);
    public const uint DriveFixed = 3;

    // fileapi/nf-fileapi-getvolumeinformationw
    [LibraryImport("kernel32.dll", EntryPoint = "GetVolumeInformationW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetVolumeInformation(
        string root, char* label, uint labelSize, uint* serial, uint* maxComponent, uint* flags, char* fileSystem, uint fileSystemSize);

    // fileapi/nf-fileapi-getdiskfreespaceexw
    [LibraryImport("kernel32.dll", EntryPoint = "GetDiskFreeSpaceExW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetDiskFreeSpaceEx(string root, out ulong freeToCaller, out ulong total, out ulong totalFree);

    // iphlpapi/nf-iphlpapi-getbestinterfaceex
    [LibraryImport("iphlpapi.dll")]
    public static partial uint GetBestInterfaceEx(byte* socketAddress, out uint index);

    // netioapi/nf-netioapi-getifentry2
    [LibraryImport("iphlpapi.dll")]
    public static partial uint GetIfEntry2(InterfaceRow* row);

    // winbase/nf-winbase-getsystempowerstatus
    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetSystemPowerStatus(out SystemPowerStatus status);

    // setupapi/nf-setupapi-setupdigetclassdevsw
    [LibraryImport("setupapi.dll", EntryPoint = "SetupDiGetClassDevsW", SetLastError = true)]
    public static partial nint SetupDiGetClassDevs(in Guid classGuid, nint enumerator, nint window, uint flags);
    public const uint PresentInterfaces = 0x02 | 0x10; // DIGCF_PRESENT | DIGCF_DEVICEINTERFACE

    // setupapi/nf-setupapi-setupdienumdeviceinterfaces
    [LibraryImport("setupapi.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetupDiEnumDeviceInterfaces(
        nint devices, nint device, in Guid interfaceClass, uint index, ref DeviceInterfaceData data);

    // setupapi/nf-setupapi-setupdigetdeviceinterfacedetailw
    [LibraryImport("setupapi.dll", EntryPoint = "SetupDiGetDeviceInterfaceDetailW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetupDiGetDeviceInterfaceDetail(
        nint devices, in DeviceInterfaceData data, byte* detail, uint detailSize, out uint required, nint device);

    // setupapi/nf-setupapi-setupdidestroydeviceinfolist
    [LibraryImport("setupapi.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetupDiDestroyDeviceInfoList(nint devices);

    // fileapi/nf-fileapi-createfilew
    [LibraryImport("kernel32.dll", EntryPoint = "CreateFileW", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint CreateFile(
        string name, uint access, uint share, nint security, uint creation, uint flags, nint template);
    public const uint GenericRead = 0x80000000, ShareReadWrite = 3, OpenExisting = 3;
    public const nint InvalidHandle = -1;

    // ioapiset/nf-ioapiset-deviceiocontrol
    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool DeviceIoControl(
        nint device, uint code, void* input, uint inputSize, void* output, uint outputSize, out uint returned, nint overlapped);

    // handleapi/nf-handleapi-closehandle
    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool CloseHandle(nint handle);

    // tlhelp32/nf-tlhelp32-createtoolhelp32snapshot
    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial nint CreateToolhelp32Snapshot(uint flags, uint processId);
    public const uint SnapProcess = 0x2;

    // tlhelp32/nf-tlhelp32-process32firstw
    [LibraryImport("kernel32.dll", EntryPoint = "Process32FirstW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool Process32First(nint snapshot, ProcessEntry* entry);

    // tlhelp32/nf-tlhelp32-process32nextw
    [LibraryImport("kernel32.dll", EntryPoint = "Process32NextW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool Process32Next(nint snapshot, ProcessEntry* entry);

    // processthreadsapi/nf-processthreadsapi-openprocess
    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial nint OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint processId);
    public const uint QueryLimitedInformation = 0x1000;

    // winbase/nf-winbase-queryfullprocessimagenamew
    [LibraryImport("kernel32.dll", EntryPoint = "QueryFullProcessImageNameW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool QueryFullProcessImageName(nint process, uint flags, char* name, ref uint size);

    // dxgi/nf-dxgi-createdxgifactory1
    [LibraryImport("dxgi.dll")]
    public static partial int CreateDXGIFactory1(in Guid interfaceId, out nint factory);

    // pdh/nf-pdh-pdhopenqueryw
    [LibraryImport("pdh.dll", EntryPoint = "PdhOpenQueryW")]
    public static partial uint PdhOpenQuery(nint dataSource, nint userData, out nint query);

    // pdh/nf-pdh-pdhaddenglishcounterw
    [LibraryImport("pdh.dll", EntryPoint = "PdhAddEnglishCounterW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial uint PdhAddEnglishCounter(nint query, string path, nint userData, out nint counter);

    // pdh/nf-pdh-pdhcollectquerydata
    [LibraryImport("pdh.dll")]
    public static partial uint PdhCollectQueryData(nint query);

    // pdh/nf-pdh-pdhgetformattedcounterarrayw
    [LibraryImport("pdh.dll", EntryPoint = "PdhGetFormattedCounterArrayW")]
    public static partial uint PdhGetFormattedCounterArray(nint counter, uint format, ref uint size, out uint count, byte* items);
    public const uint FormatDouble = 0x200;

    // pdh/nf-pdh-pdhgetrawcounterarrayw
    [LibraryImport("pdh.dll", EntryPoint = "PdhGetRawCounterArrayW")]
    public static partial uint PdhGetRawCounterArray(nint counter, ref uint size, out uint count, byte* items);
    public const uint MoreData = 0x800007D2; // PDH_MORE_DATA

    // pdh/nf-pdh-pdhclosequery
    [LibraryImport("pdh.dll")]
    public static partial uint PdhCloseQuery(nint query);
}
