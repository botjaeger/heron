using System.Runtime.InteropServices;

namespace Heron.Probe;

// The memory layout of the Windows structures, for 64-bit Windows (x64 and arm64 are the same).
// The tests check every size and offset against a C compiler's answer.

/// https://learn.microsoft.com/en-us/windows/win32/api/psapi/ns-psapi-performance_information
[StructLayout(LayoutKind.Sequential)]
public struct PerformanceInformation
{
    public uint Size;
    public nuint CommitTotal, CommitLimit, CommitPeak, PhysicalTotal, PhysicalAvailable, SystemCache;
    public nuint KernelTotal, KernelPaged, KernelNonpaged, PageSize;
    public uint HandleCount, ProcessCount, ThreadCount;
}

/// https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-system_power_status
[StructLayout(LayoutKind.Sequential)]
public struct SystemPowerStatus
{
    public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag;
    public uint BatteryLifeTime, BatteryFullLifeTime;
}

/// PDH_RAW_COUNTER_ITEM_W with its PDH_RAW_COUNTER.
/// https://learn.microsoft.com/en-us/windows/win32/api/pdh/ns-pdh-pdh_raw_counter
[StructLayout(LayoutKind.Explicit, Size = 48)]
public struct PdhRawItem
{
    [FieldOffset(0)] public nint Name;
    [FieldOffset(8)] public uint Status;
    [FieldOffset(24)] public long FirstValue;
}

/// PDH_FMT_COUNTERVALUE_ITEM_W with its PDH_FMT_COUNTERVALUE.
/// https://learn.microsoft.com/en-us/windows/win32/api/pdh/ns-pdh-pdh_fmt_countervalue
[StructLayout(LayoutKind.Explicit, Size = 24)]
public struct PdhFormattedItem
{
    [FieldOffset(0)] public nint Name;
    [FieldOffset(8)] public uint Status;
    [FieldOffset(16)] public double Value;
}

/// MIB_IF_ROW2, only the fields the probe uses. The MAC addresses in it are left out.
/// https://learn.microsoft.com/en-us/windows/win32/api/netioapi/ns-netioapi-mib_if_row2
[StructLayout(LayoutKind.Explicit, Size = 1352)]
public unsafe struct InterfaceRow
{
    [FieldOffset(8)] public uint Index;
    [FieldOffset(28)] public fixed char Alias[257];
    [FieldOffset(542)] public fixed char Description[257];
    [FieldOffset(1128)] public uint Type;
    [FieldOffset(1156)] public uint OperStatus;
    [FieldOffset(1208)] public ulong InOctets;
    [FieldOffset(1280)] public ulong OutOctets;
}

/// https://learn.microsoft.com/en-us/windows/win32/api/tlhelp32/ns-tlhelp32-processentry32w
[StructLayout(LayoutKind.Explicit, Size = 568)]
public unsafe struct ProcessEntry
{
    [FieldOffset(0)] public uint Size;
    [FieldOffset(8)] public uint ProcessId;
    [FieldOffset(44)] public fixed char ExeFile[260];
}

/// https://learn.microsoft.com/en-us/windows/win32/api/setupapi/ns-setupapi-sp_device_interface_data
[StructLayout(LayoutKind.Sequential)]
public struct DeviceInterfaceData
{
    public uint Size;
    public Guid InterfaceClass;
    public uint Flags;
    public nuint Reserved;
}

/// https://learn.microsoft.com/en-us/windows/win32/power/battery-query-information-str
[StructLayout(LayoutKind.Sequential)]
public struct BatteryQuery
{
    public uint Tag;
    /// 0 is BatteryInformation.
    public int Level;
    public int AtRate;
}

/// https://learn.microsoft.com/en-us/windows/win32/power/battery-information-str
[StructLayout(LayoutKind.Explicit, Size = 36)]
public struct BatteryInformation
{
    [FieldOffset(0)] public uint Capabilities;
    [FieldOffset(12)] public uint DesignedCapacity;
    [FieldOffset(16)] public uint FullChargedCapacity;
}

/// https://learn.microsoft.com/en-us/windows/win32/api/dxgi/ns-dxgi-dxgi_adapter_desc1
[StructLayout(LayoutKind.Explicit, Size = 312)]
public unsafe struct AdapterDescription
{
    [FieldOffset(0)] public fixed char Description[128];
    [FieldOffset(272)] public nuint DedicatedVideoMemory;
    [FieldOffset(296)] public uint LuidLow;
    [FieldOffset(300)] public int LuidHigh;
    [FieldOffset(304)] public uint Flags;
}
