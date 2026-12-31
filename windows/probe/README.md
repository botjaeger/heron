# heron-probe for Windows

A small console program. It prints each reading that Heron can take on a Windows PC, once, and exits.
It takes about 2 seconds, because a rate needs two samples 1 second apart.

It only reads. It needs no administrator rights and no driver. It changes nothing on the PC.
It hides the user name, the computer name, IP addresses and MAC addresses (`[hidden]`).

It never reads out the serial number of a part.

The names, the sizes, the cores, the memory modules and the drives were compared with Windows on one real PC
(an AMD desktop with two drives, 2026-12-31). The check list below is for the other lines and for other PCs.

## Run it on a PC

With the .NET 10 SDK on the PC:

```powershell
dotnet run --project windows/probe
```

Without .NET on the PC: make one file on any computer that has the SDK, then copy it to the PC.

```sh
dotnet publish windows/probe -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -o windows/probe/bin/x64
dotnet publish windows/probe -c Release -r win-arm64 --self-contained -p:PublishSingleFile=true -o windows/probe/bin/arm64
```

Then run `heron-probe.exe` in a terminal (not as administrator).

The tests run on any system: `dotnet run --project windows/probe-tests`. The exit code is 1 when a case fails.

## A missing reading

A reading that the PC cannot give has no line. Its name is in the last line, `Not available on this PC: ...`.
A line such as `(GPU failed: ...)` on the error output means that a call broke. That is a defect in the probe. Report it.

Two things are left out for every PC:

- **Temperatures and fan speeds.** No documented user-mode API gives them reliably on a consumer PC.
- **CPU clock.** The documented value (`CurrentMhz`) is the maximum clock times the throttle. It is not a measured clock.

## Check list: compare with Task Manager

Open Task Manager (Ctrl+Shift+Esc) beside the terminal. Run the probe three times: at rest, with a video or a game,
and during a large copy or download. Rates and loads move all the time, so look for the same size, not the same digit.

| Done | Line | Task Manager field | It is right when |
|---|---|---|---|
| [ ] | `CPU` | Performance > CPU, name at the top right | same name |
| [x] | `CPU cores` | Performance > CPU > Cores | same number |
| [ ] | `CPU load` | Performance > CPU > Utilization | within about 5 points at rest. Under load, a Windows version that weighs the load by the clock can show more |
| [ ] | `CPU load parts` | Performance > CPU, right click on the chart > Show kernel times | user and system together are the `CPU load` line |
| [ ] | `Load of each core` | Performance > CPU, right click the graph > Change graph to > Logical processors | same number of processors, the same ones are busy |
| [ ] | `GPU` | Performance > GPU, name at the top right | one `GPU` for each GPU there, same names |
| [ ] | `GPU load` | Performance > GPU, percent in the left list | within about 5 points |
| [ ] | `GPU dedicated memory` | Performance > GPU > Dedicated GPU memory | same used value and total, to about 0.2 GB |
| [ ] | `Memory` | Performance > Memory > In use | same used value, to about 0.2 GB. The total is the usable memory: a little less than the installed memory |
| [ ] | `Committed memory` | Performance > Memory > Committed | same two values |
| [x] | `Memory module` | Performance > Memory > Speed, Slots used | one line for each module, same size and speed |
| [x] | `Drive` | Performance > Disk, name at the top right | same model and kind for each letter |
| [ ] | `Volume` | File Explorer > This PC | each fixed drive with a letter, same free and total |
| [ ] | `Disk rate` | Performance > Disk > Read speed, Write speed | same size during a large copy; same disk number and letters |
| [ ] | `Network` | Performance > Wi-Fi or Ethernet | the adapter in use. With a VPN on, the line can show the VPN adapter |
| [ ] | `Network rate` | Performance > Wi-Fi or Ethernet > Send, Receive | same Mbps or Kbps during a download |
| [ ] | `Battery`, `On AC power`, `Battery charging` | Settings > System > Power & battery | same percent; pull the plug and run again: `On AC power: no` |
| [ ] | `Battery time left` | Settings > System > Power & battery | only on battery power; can be missing in the first minutes |
| [ ] | `Battery full charge` | `powercfg /batteryreport` > Installed batteries | same FULL CHARGE CAPACITY and DESIGN CAPACITY |
| [ ] | `Up time` | Performance > CPU > Up time | same time |
| [ ] | `Top programs by CPU` | Processes, sorted by CPU | the same programs at the top during a steady load |
| [ ] | `Top programs by memory` | Processes, sorted by Memory | the same programs, similar values |

About the last two rows: the probe adds all processes with the same file name. Task Manager groups by app, so a row can differ:

- `svchost.exe` is one row here and many `Service Host` rows in Task Manager.
- An app that starts helpers with another file name (for example a web view) has them in a row of their own here.
- Memory is the private working set. Task Manager leaves out suspended apps.

Check these PCs too:

- [ ] A desktop with no battery: no battery line, and `battery` in the last line.
- [ ] A German Windows: the same lines as on an English one.
- [ ] A PC with two GPUs: `GPU 0` and `GPU 1`, each with its own load.
- [ ] A PC with an arm64 processor: `heron-probe.exe` from `win-arm64` starts, and the CPU name is right.
- [ ] Network off: no network line.
- [ ] A normal user account (no administrator): no line is missing that an administrator gets.
- [ ] No line shows a name of a person, the computer name or an address.
