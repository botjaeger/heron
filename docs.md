# Heron developer docs

How Heron is built, where every number comes from, and how to check, release and learn from it.
The product overview is in [README.md](README.md). The rules for changing the code are in
[AGENTS.md](AGENTS.md), which Claude Code also reads through [CLAUDE.md](CLAUDE.md).

- [Architecture](#architecture)
- [Where each number comes from](#where-each-number-comes-from)
- [AI plan usage](#ai-plan-usage)
- [Hardware quirks the code handles](#hardware-quirks-the-code-handles)
- [Checks](#checks)
- [Windows and the shared core](#windows-and-the-shared-core)
- [Updates (Sparkle)](#updates-sparkle)
- [Website](#website)
- [Distribution](#distribution)
- [Learning Swift with this code](#learning-swift-with-this-code)
- [More docs](#more-docs)

## Architecture

```
Sources/
  CSystem/      C: SMC (fans, temperatures), HID temperature sensors, IOReport energy. Private APIs.
  HeronCore/    Swift, no UI: one sampler per subsystem, Snapshot model, history, alerts, AI usage.
  HeronUI/      SwiftUI: overview and detail panels, menu bar item, Settings, AI usage, icons, theme, warnings.
  Heron/        The app: status item, popover, detail panel windows, windows, notifications, Sparkle,
                the AI shortcut, reload on install, `Heron usage --json`.
  heron-probe/  CLI that prints every reading once.
  heron-snap/   Renders every screen to PNG (light and dark) and the app icon.
Tests/          HeronCoreTests (samplers, maths, AI parsing) and HeronUITests (views, settings, guards).
packaging/      Info.plist, AppIcon.icns, make-app.sh, install.sh, make-dmg.sh
scripts/        check.sh (the gate runner), check.ps1 (the same for Windows), install-hooks.sh, release.sh
core/           Rust: the logic both apps need, its C interface and the shared cases (see Windows)
windows/        C#: the Windows app (app, app-core and their tests) and its readings probe
site/           The website: index.html and real screen renders (see Website)
```

**Data flow.** `Monitor` (HeronCore, `@MainActor`) owns the samplers. A timer fires every second;
the samplers run on one serial background queue (`Samplers`, never touched anywhere else) and the
result is applied on the main thread as a `Snapshot` plus a 24-hour `MetricHistory`. Views read
them through Observation (`@Observable`) and redraw on their own. After each sample the app redraws
the menu bar item (only when its picture changes) and evaluates the alert rules.

**History.** One value per second whatever the sampling interval, so "10 min" always covers ten
minutes: a reading fills the seconds it stands for, up to one and a half intervals
(`MetricHistory.longestFill`). The popover and the Heron window read once as they open
(`Monitor.refresh`), so a slow interval never opens on an old reading. The main graphs keep every second for 24 hours. Panel rows (power rails, memory parts,
sensor groups, fans, each core) keep a `TieredHistory`: every second for 10 minutes, 10-second
averages for an hour, 2-minute averages for 24 hours.

**History kept across restarts.** `HistoryArchive` writes every graph to one flat binary file,
`~/Library/Application Support/Heron/history.bin` (about 7 MB when full), every 5 minutes off the
main thread, on quit and before a reload (one serial queue, so Clear never races a write; mode 0600), and reads it once at launch. Not a database: the graphs
are fixed-size rings read whole, so a write is one sequential block and nothing touches the disk
in between (measured, debug build, full history: write 0.16 s, read 0.22 s). A file that is damaged
(FNV-1a checksum), from another format version or older than 24 h is ignored. The time Heron was
not running is not filled in. Settings › General › Clear History… empties every graph and deletes
the file. The smoke run, tests and heron-snap never touch it.

**Menu bar.** One status item. By default it is the Heron icon alone; Settings › Menu Bar
turns on metrics drawn inside it, each in a variant: CPU, GPU and memory as a labelled bar, a
percentage, a bar graph or a gauge; memory used or available GB and pressure; the hottest, CPU,
GPU or SSD temperature; network up and down; disk free, used or %; fans in rpm or % of maximum;
the battery icon and %; AI plan limits. Plus colour, spacing, the icon, "turn red", and labels
beside their value or above it (`AppSettings.menuLabelPlacement`; the AI label stacks too). The
items are dragged into order; the page previews the item live (`MenuBarStrip`) on a light or dark
bar, normal or hot.

**Popover and panels.** Clicking the item opens the overview: every section as a card in
the order set on the Overview page (Edit), top processes with their app's icon (`ProcessIcon`: the running app's,
else its bundle's, else `DefaultProcessIcon`). Resting the pointer on a card (or clicking it, or
↑ ↓ → Return) opens its detail panel beside the popover; resting on a row with a history opens that
history beside the panel, like a submenu, 1 minute to 24 hours. Esc steps back. Its footer opens
Activity Monitor, the Heron window and Settings. A closed popover and hidden panels let go of their
views, so Heron idles at about 1% CPU.

**The Heron window.** One window (`SettingsView`, routed by `SettingsRoute`), 760 × 560 pt or
larger: a sidebar (`WindowShell`; the button or View › Hide Sidebar hides it), and the page beside it
under one header with the page's own controls and a search. The search lists the pages that have
what you type and names the option (`HeronPage.matching`). The pages:

- Overview (`OverviewPage`): Right Now, the most serious state from `Warnings`, over the wave of its
  history; Also, the other states and the AI limits that need a look (three rows at most); then a
  tile for each section in overview order. Edit (`OverviewEditor`) drags the tiles into order and
  shows or hides each.
- One page per hardware section (`HeronPages`: `DetailPageModel`, what each page shows; `PageUsage`
  draws it): the readings, one chart with the hover time in local time, then the lists. A click on
  a reading or a row puts its history in the chart. The header has the range (`AppSettings.graphRange`,
  the same one as Settings › General) and View Options, what the page and its panel show.
- AI Usage (`AIUsageCards`): each account's limits, money and tokens.
- Settings, one page per pane: General (Update every, 1 s, 2 s, 5 s or 1 min, is the sampling
  interval and is only here), Menu Bar (a table with one row per item: in the menu bar, in the
  dropdown, its style), Alerts (the rules, then Recent: the last 20 notifications sent, local time,
  `AppSettings.recentAlerts`), AI Accounts (the accounts, the limits' levels, the dropdown card,
  the shortcuts) and Updates.

Every chart over time in the app is the one `TimePlot`: its scale stands beside the plot. ⌘, opens
Settings › General; ⌘1 to ⌘9 open the first pages (`AppMenu`); About and What's New open inside the
window. Every list in it is reordered by dragging (`dragReorder`). The window's charts stop
redrawing while it is not active; sampling, the menu bar and alerts go on.

**Concurrency.** Swift 6 language mode with strict data-race checking. UI types are `@MainActor`;
anything `@unchecked Sendable` or `nonisolated(unsafe)` carries a comment saying why it is safe.

## Where each number comes from

| Reading | Source | Public API? |
|---|---|---|
| CPU per core | `host_processor_info`; P/E cores from `IODeviceTree:/cpus` `cluster-type` | yes |
| Memory | `host_statistics64(HOST_VM_INFO64)`, swap `vm.swapusage`, pressure `kern.memorystatus_vm_pressure_level`, pressure % from `kern.memorystatus_level` | yes |
| Disk | `FileManager.mountedVolumeURLs`, throughput and bytes since boot from `IOBlockStorageDriver` "Statistics"; read-only volumes from `volumeIsReadOnlyKey` (they are never "nearly full") | yes |
| Network | `sysctl(NET_RT_IFLIST2)` (64-bit counters), primary interface from SystemConfiguration | yes |
| Battery | `IOPSCopyPowerSourcesInfo` + `AppleSmartBattery` registry (`BatteryData` for health) | yes |
| Power adapter | `IOPSCopyExternalPowerAdapterDetails`: `Watts`, and the kind from `Name`, `Description` ("pd charger": USB-C Power Delivery) or `IsWireless` | yes |
| Top processes | `proc_listallpids` + `proc_pid_rusage` (CPU time converted with the mach timebase) | yes |
| GPU | `IOAccelerator` → `PerformanceStatistics` → `Device Utilization %`; the number of cores from its `gpu-core-count` | undocumented |
| Temperatures | SMC `T…` keys (fallback: HID sensors, page 0xff00 usage 5) | private |
| Fans | SMC `FNum`, `F<n>Ac/Mn/Mx/Tg` | private |
| Power | IOReport "Energy Model" (`CPU Energy`, `GPU Energy`, `ANE…`, `DRAM…`, display engines `DISP…`) | private |
| CPU clocks | IOReport "CPU Stats" state residency, frequency tables from the `pmgr` registry entry (`voltage-states1/5-sram`) | private |
| Charge limit | powerd's `/Library/Preferences/com.apple.powerd.charging.plist` (`manualChargeLimit` policy), read only | undocumented |
| Claude usage | `api.anthropic.com/api/oauth/usage` (5 hours, Weekly, Sonnet, scoped models, Extra usage), `…/usage?cedar_ember=1` (limit resets and their kind), `/api/oauth/profile` (plan) | undocumented |
| ChatGPT usage | `chatgpt.com/backend-api/wham/usage`, `…/rate-limit-reset-credits`, `…/analytics/daily-workspace-usage-counts` (tokens, last 30 days); Today and Yesterday in local days from the Codex CLI's session logs (`$CODEX_HOME/sessions/**/*.jsonl`, `token_count` events), read only | undocumented |
| OpenCode usage | `opencode.ai/zen/go/v1/usage`, `/console/api/go/status` (plan) | undocumented |
| Antigravity usage | `agy usage --json`, the Antigravity CLI's own command (each model group's weekly and 5-hour limits) | yes |

Heron never writes the SMC, pmset or any system setting, and has no root helper.

## AI plan usage

Claude, ChatGPT (Codex), OpenCode and Antigravity limits, following [OpenUsage](https://github.com/robinebers/openusage)
(MIT): the same endpoints, sign-in flows and ranking rules, in Heron's own design.

- **Sign-ins.** Browser sign-in (Claude, ChatGPT) or a device code (OpenCode); tokens live in
  Heron's own Keychain items (`app.heron.ai.accounts`) and renew themselves. "Use Claude Code's
  sign-in" / "Use Codex's sign-in" borrow the login the CLI saved: read each time, never renewed or
  written back (a renewal would sign the CLI out).
  Antigravity only has the CLI's sign-in: Heron runs `agy usage --json` (`AntigravityCLI`) and never
  sees the Google sign-in, because Google does not let other apps use it. Signed out, it asks for
  `agy login` in Terminal; Heron never starts that sign-in. The report has no plan, money or tokens. "Sign in again…" (Settings › AI Accounts, the AI Usage page, the panel;
  only once a sign-in has expired) replaces an account's sign-in and keeps its name, place and settings; another login is refused.
- **Refresh.** Every 5 minutes, one request per account at a time, with backoff and `Retry-After`.
  Nothing else leaves the Mac; the only AI network calls are the endpoints in `AIProviders.swift`
  and the ones the Antigravity CLI makes.
- **The panel.** Every account's limits, money and tokens. The overview card shows the limits you
  chose, or the ones pinned; the menu bar item the ones ticked in Settings › Menu Bar.
- **Limit resets.** Each reset says what it refills: Claude marks grants as 5-hour, weekly, Fable
  or full (`ClaudeAPI.kind`, the rule Claude Code uses); ChatGPT credits always refill the 5-hour
  and weekly limits (full). Which rows a reset refills comes from the grant's `clears` (Claude) or
  is both limits (ChatGPT), kept as `AIResetGrant.refills`. The "Limit resets" row opens beside the
  panel like a history (`HistorySource.aiResets`, `AIResetsPage`): a 30-day strip of when each
  free reset expires (diamonds) and when each limit it refills resets by itself (dots) or is out
  (`AIResetPlan`). The weekly limit always has its line. A hollow diamond at the strip's end stands
  for resets that expire later or have no date (`AIResetPlan.beyond`). The dates are also written
  under the strip (`AIResetFacts`), then one sentence on what matters most (`AIResetPlan.advice`:
  use the week up before it resets, and before a free reset expires within 7 days), each kind with what it would give back now, and "Use…".
  Hovering the strip lights the day under the pointer and reads it out (`AIResetPlan.day(at:)`):
  the date, how many days away, and the free resets that expire, the limits that reset and the time out on it. Amber
  when a free reset expires within 7 days (`Warnings.resetSoon`). Spending one always asks first.
- **Local time.** Every day Heron shows is a local day. ChatGPT's analytics only has whole UTC days
  (`group_by` takes day, week or month; no hours), so Today and Yesterday come from the Codex CLI's
  own logs; checked against ChatGPT's totals on real data.
- **Command line.** `Heron usage --json` prints the last readings, including each reset's kind.

## Hardware quirks the code handles

Learned on an M3 Max:

- Dozens of SMC temperature keys report a fixed 40.0 °C (unused slots). Whole-number values shared
  by 4+ keys are dropped (`SensorNaming.droppingPlaceholders`).
- Idle CPU clusters' keys switch between real values and -4.0 °C, so every reading (not only the
  start-up scan) is filtered to 5–130 °C (`SensorNaming.plausible`).
- There are 58 CPU hotspots; single ones touch 99 °C under ordinary load. A component's temperature
  is the average of its sensors (`SensorStats`); "Hottest sensor" is the maximum.
- 160 of 274 temperature keys have no known name; they are only read while
  "Hide Unnamed Sensors" (Sensors & Fans › View Options) is off.
- Binned chips skip core numbers (no `cpu9`), so cores are ordered by `cpu-id`, not by name.
- IOReport energy arrives in lumps every ~2 s; `PowerWindow` averages lumps over 10 s.
- The energy model has 300+ channels; `CPU Energy` already contains `EACC_CPU`/`PACC*_CPU`.
- The kernel's page size (16 KB) comes from `host_page_size`, the unit of `host_statistics64` counts.

## Checks

`scripts/check.sh` is the one gate runner. It runs these in order, timing each and stopping at the
first failure; its builds use `.build/gate` with warnings as errors, so a warning cached by an
earlier build still fails.

| Check | Command |
|---|---|
| Formatting (`.swift-format`) | `swift format lint --strict --recursive Sources Tests Package.swift` |
| Lint (`.swiftlint.yml`; `brew install swiftlint`) | `swiftlint lint --strict` |
| Site links: every local file and in-page `#anchor` `site/index.html` links to exists | (in `check.sh`) |
| Rust core: format, lint and tests (needs [Rust](https://rustup.rs)) | `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test` in `core/` |
| Windows app, only when the .NET 10 SDK is installed (without it, the runner says "SKIPPED") | `cargo build --release` in `core/`, then `core/csharp-tests`, `dotnet build windows/app` for x64 and ARM64, `windows/app-core-tests`, `windows/app/tests`, `windows/probe-tests` |
| Debug build, every target, 0 warnings | `swift build` |
| Release build | `swift build -c release` |
| Tests (unit, guards, live cross-checks on this Mac) | `swift test` |
| Every screen in light and dark, as PNG | `swift run heron-snap <folder> [name…]` (names: only the renders that start with one) |

`--fast` runs format, lint, site links, the Rust core and the debug build (the pre-commit hook runs the
same on the staged Swift files, without site links and the Rust core; pre-push runs the full set); `--fix` applies the
formatter and SwiftLint's autofixes (always run the full gate after it: one autofix once broke the
build). `scripts/install-hooks.sh` turns on `.githooks` in a git clone: pre-commit checks the
staged files, pre-push runs the full `check.sh`. Formatter and linter choices and their reasons:
[docs/tooling.md](docs/tooling.md).

The website's images are not a gate: after a change to a surface the site shows, run
`swift run heron-snap <folder>` then `scripts/site-images.sh <folder>` (WebP frames and
`cards.json` into `site/img`, see [Website](#website)).

By hand, never in `check.sh`:

| Check | Command |
|---|---|
| Every reading once | `swift run heron-probe` |
| Bundle and signature | `packaging/make-app.sh` then `codesign --verify --deep --strict dist/Heron.app` |
| App end to end, quits by itself | `HERON_SMOKE_SECONDS=8 swift run Heron` |
| Install (the running copy reloads itself within 2 s) | `packaging/install.sh` |

**The smoke run** opens every window, the popover and a detail panel, logs where the panel sits
against its card, drives the popover with posted events (a click on a panel row, Esc three times, a
click outside), checks that the closed popover and hidden panels let go of their views, that
Privacy Mode hides every window and the Settings sheet from recordings (the status item's own window
ignores it on macOS 27.2), that the first readings have arrived, and measures idle CPU with
everything closed. Any `SMOKE FAIL:` line is a failure. It never moves the
real pointer, but it does put windows on your screen for a few seconds.

**Live tests** (`LiveCrossCheckTests`) compare the public readings with a second, independent
macOS API (our 64-bit network counters with `getifaddrs`, our CPU load with `host_statistics`,
memory with `sysctl`, the startup disk with `statfs`, the battery with its registry entry), so a
parsing mistake shows up as a mismatch instead of a believable wrong number. Readings with no second
source are held to their own bounds: fans within their minimum and maximum, CPU clocks inside their
frequency tables, disk totals since boot only growing.

**Guard tests** enforce whole classes of past defects: one source per reading, one rule per
warning, colours only from the palette, no `.global` frames, every setting reset and shown in
Settings, no "(UTC)" labels, and more. Each class, its rule, its guard and every instance found are
listed in [docs/workstreams/heron-defect-classes.md](docs/workstreams/heron-defect-classes.md) and
[docs/workstreams/heron-redesign-defect-classes.md](docs/workstreams/heron-redesign-defect-classes.md).
Every new test is negative-controlled: break what it guards, watch it fail, restore byte for byte.

## Windows and the shared core

The Windows app runs on Windows 11. It is a zip with no installer and no signature (see
[Distribution](#distribution)); it updates itself (see [Updates on Windows](#updates-on-windows)). The Mac app does not use the Rust core: it keeps
its Swift code, and that code decides what is correct.

- **`core/heron-core`** is pure logic: the providers' answers, pace, ranking, reset plan and AI
  alerts, formatting and warning rules. It reads no clock, file, network or environment. The caller
  gives the time, the time zone and the clock style. Its one entry point is
  `call(request) -> answer`, JSON in and out: `{"op": "...", "input": {...}}` gives `{"ok": ...}` or
  `{"error": "..."}`.
- **`core/heron-core-ffi`** is the C interface (`include/heron_core.h`): `heron_core_call`,
  `heron_core_free` and `heron_core_version`. A Rust panic becomes an error answer.
- **`core/fixtures`** holds the shared cases. The Swift tests and `cargo test` run the same files, so
  the two versions cannot drift apart. After a deliberate change in Swift, write the new answers with
  `HERON_WRITE_FIXTURES=1 swift test --filter SharedCoreFixture`, read the diff, then change the Rust
  code until its tests pass. Never put a real account name, token or id in a case.
- **`core/csharp-tests`** calls the library from C# (.NET 10), the language of the Windows app.
- **`windows/probe`** prints every reading that Windows gives without a driver, once. Compare it with
  Task Manager on a real PC. The app compiles the same files, so the two cannot differ. Windows gives
  no safe temperature or fan reading, so the Windows app does not show them.
- **`windows/app-core`** is the app with no window: the readings loop, history, alerts, AI sign-in and
  refresh, and the placement of the overview. It calls the Rust core for all shared logic. It knows
  Windows only through the interfaces in `Contracts.cs`, so its tests run on a Mac.
- **`windows/app`** is the UI (WinUI 3) and the Windows side of those interfaces: one taskbar icon, the
  strip of live items beside it, the overview, the panels, the Heron window, Settings, Credential Manager and notifications. The UI is C#
  only, with no `.xaml` file, because the XAML compiler runs only on Windows. This way a Mac can compile
  the app. A Mac cannot run it.

The screens of the Windows app are those of the Mac app: the sidebar, the Overview page with its hero and tiles, one
page for each part with its readings and lists, the search and the settings panes. The Mac decides how they look.
These differences are on purpose: no temperatures, fans or memory pressure (Windows gives none), the Taskbar page in
place of Menu Bar, no beta versions, the release notes on the web page of the release, and the recent alerts are in memory only, so no file holds the text of an alert.

Heron has one version for the Mac and for Windows: the newest entry of `Changelog.entries`
(`HeronUI/Dialogs.swift`). `windows/app/Heron.csproj` reads it from there, as `packaging/make-app.sh` does.

The load of each logical processor comes from the counter `Processor Information, % Processor Time`; the load of the
CPU comes from `GetSystemTimes`. Every animation of the Windows app is in `windows/app/Motion.cs`, with the curves of
the Mac's `Motion`; nothing moves when the animation effects of Windows are off.

`dotnet run --project windows/snap [folder]` draws every screen of the Windows app to PNG, in light, in dark and under
the pointer. Its windows stay outside the screen and never take the focus. The PC, the account and the provider in it
are those of the tests, so it sends nothing. It shows no taskbar icon and no dialog.

The strip is the menu bar item of Windows: the live items the user turned on, left of the tray icons. Windows has no place
for them, so `StripWindow` is a window of Heron's own above the taskbar. It changes nothing in Explorer. It hides when no
item is on, when the taskbar hides or has no room, and while an app fills the screen; the tray icon is always there.
While Start or the taskbar has the focus after Start opens, Windows lifts the taskbar above every normal window, so the
strip is behind it until another window gets the focus. `SetWindowPos` cannot change that.
A child of the taskbar (`SetParent`) stays in view there. It was tried and taken back: with Heron suspended and a click on
the strip, the taskbar stopped answering and Windows ended Explorer (AppHangXProcB1, with the name of Heron.exe).
`Strip.cs` in `app-core` decides what it says, `StripPicture` draws it with GDI+, for the taskbar and for the preview on the
Taskbar page. Its sizes are those of `MenuBarLabel`.

The parts have names on every card. The cores and the memory modules (size, kind, speed, maker, slot) come from the
firmware table (SMBIOS, `GetSystemFirmwareTable`); serial numbers are never read out of it. The model and the kind of a
drive come from `IOCTL_STORAGE_QUERY_PROPERTY`, which needs no administrator, and the rates of each drive letter from
the counter `LogicalDisk`. `PartNames` makes the short name ("Ryzen 5 3600"), on both systems.

One rule says which drives show, on both systems (`HeronModel.Drives.cs`, `DriveSummary` in `Drives.swift`): each
internal drive is in the overview until the user turns it off (View options › Show Drives). One that is off shows nowhere
and warns nowhere, also when it is nearly full; an external one that the user never chose shows in the overview only when
it is nearly full. The drives in the taskbar or the menu bar are a list of their own, and so are the alerts.

Drive sizes are those of File Explorer: 1 GB is 1,073,741,824 bytes, cut to three digits (`Text.DiskBytes`). The
"10 GB" of the warning and of the alert is that GB too. The Mac counts 1,000,000,000 bytes, as macOS does, so
this is not in the shared core.

The app keeps its settings and history in `%LocalAppData%\Heron`. Its AI sign-ins are in Windows
Credential Manager, never in a file. It reads a borrowed Claude Code or Codex sign-in each time, and
never renews or changes it.

To run the app, use a Windows 11 PC with Rust and the .NET 10 SDK:

```powershell
cargo build --release --manifest-path core/Cargo.toml
dotnet run --project windows/app
```

On Windows, `scripts/check.ps1` is the gate runner (`-Fast` for the quick part).

### Updates on Windows

`Updater` (`windows/app-core/Updater.cs`) does what Sparkle does on the Mac. Once a day, or when the user asks, it reads
the list of releases from GitHub and takes the newest `windows-v…` that is newer than this Heron: no draft, no
pre-release, only `Heron-Windows.zip` from this repository. The request has the name "Heron" and nothing about the user.
The download goes to `%LocalAppData%\Heron\Update`; its size and SHA-256 must be those that GitHub gives for the file.
Heron then unpacks it there, and the running copy is not touched.

A program cannot replace its own files. So when Heron quits (or on Restart Heron Now) it starts the new `Heron.exe` with
`--install-update`. That one waits for the end of the old one, moves each old file aside and copies the new one. Files
that are not Heron's stay. When one file cannot be replaced, all go back, and the next start says so. If the PC was turned
off with Heron open, the install runs at the next start.

- **What protects it:** HTTPS and GitHub's own checksum. The zip has no signature, so an update is as safe as the GitHub
  account that publishes it, the same as a download by hand. The Mac is stronger here: its feed needs the Sparkle key too.
- **Only a release updates itself.** `scripts/package-windows.ps1` builds with `HeronUpdates=true`. Any other build says
  "Updates are off in this build" and asks nobody.
- **Never delete or rename the asset or the tag** of the newest Windows release: every copy looks for them.

## Updates (Sparkle)

Releases update themselves with Sparkle. Sparkle runs only in a build that carries the update feed
and the public key (`SUFeedURL`, `SUPublicEDKey`): `scripts/release.sh` builds those. `swift run`
and `install.sh` builds have neither, so updates stay off there and a development copy never
"updates" itself to a release.

- **Feed:** `https://github.com/botjaeger/heron/releases/latest/download/appcast.xml`, the newest
  stable release's `appcast.xml`. Each entry carries the version, the build number (the commit
  count), macOS 14.0 as the minimum, the DMG's size and EdDSA signature, and the release notes.
- **Key:** the private key lives only in the maintainer's login keychain (`generate_keys --account
  heron`); the public half is `packaging/sparkle-ed.pub`. Sparkle installs only a DMG whose
  signature matches it.
- **Heron's own face:** `HeronUserDriver` (`Sources/Heron/UpdateDriver.swift`) replaces Sparkle's
  windows and moves one `UpdateState` (`AppServices.update`) that every surface reads: Settings ›
  Updates, the update window (`UpdateView`), About, the dot on the menu bar icon, the strip above
  the overview's footer and the right-click menu item. Guard: `everyUpdateSurfaceReadsTheOneState`.
- **When it shows:** the daily check only marks a new version as waiting (dot, strip, "Update to
  Heron 1.1.0…") and opens nothing; Check Now, or choosing the waiting update, opens the update
  window. A downloaded update installs when Heron quits; Restart Heron Now installs it at once.
  With "Install updates automatically" it downloads and installs on quit with no mark at all.
- **Notes:** the update window shows the new version's `Changelog.entries` entry, which the feed
  carries as HTML (`ReleaseNotes`, written by `Heron changelog --notes <version>`). Add every release
  to `Changelog.entries` (`HeronUI/Dialogs.swift`); `release.sh` refuses a version without one.
  After an update Heron opens What's New once.
- **Beta:** a pre-release's entry, marked `<sparkle:channel>beta</sparkle:channel>`, is added to the
  stable release's feed; Settings › Updates › Beta opts in.
- **End-to-end test:** `HERON_UPDATE_TEST` on a test copy (its own bundle id, `BUNDLE_ID=…` for
  `make-app.sh`, so it never shares the real app's settings) served a feed from a local server:
  `1` installs at once in the background, `buttons` presses Check Now, Install Update and Restart
  Heron Now in code, `scheduled` runs the daily check's path and only logs. Verified 2026-11-26:
  9.0.0 → 9.0.1 on both paths, the scheduled one marked 9.0.1 as waiting with no window.

## Website

`site/` is the website: one static `index.html` (no build step, system fonts, no libraries) and its
icon and share image in `site/img`. `.github/workflows/pages.yml` publishes it to GitHub Pages when
`site/` changes on `main` (Settings › Pages › Source: GitHub Actions; the free plan needs a public
repo). `scripts/check.sh` checks that every local file and `#anchor` the page links to exists.

- **Heron Paper.** The page is light for everyone, whatever the system appearance, in the app's
  paper palette: sheets on a warm desk, the midnight icon (`HeronMark`'s geometry, no tick
  marks), metric colours from `Theme.Palette`. Download is navy on paper, in the bar that stays at
  the top, in the intro and in Get Heron.
- **Try it on the page.** The overview, its panels and the AI usage card are real `heron-snap`
  renders (`site-*`: ten minutes of seeded sample readings around a calm Mac, no process list, an
  example local IP, the example AI accounts). Eight frames of the popover and of each panel, four
  seconds apart, loop every 1.5 s (still with reduced motion, paused in a background tab), so
  numbers and graphs move as they would. `scripts/site-images.sh <snap folder>` turns them into
  WebP in `site/img` with `cards.json`: each card's frame in the popover, where the page puts the
  button that opens its panel, and each frame's readings, which the HTML menu bar item uses so the
  two agree. `Monitor.preview` gives the frames their history.
- **The share image is a real render**: `img/overview-light.png`, `heron-snap`'s
  `page-overview-cool-light.png` (the Overview page: no process list, no account). Never
  publish a render that shows your own data (process lists, real AI account names); use the example
  accounts (`heron-snap` fixtures).
- **The Windows picture is a real render** too: `img/windows-overview.png` is the top 950 px of
  `page-overview-light.png` from `dotnet run --project windows/snap`, with its sample readings.
- **Claims stay true.** No feature, release or number on the page that the app or repo does not have.

## Distribution

Without an Apple Developer account, `packaging/make-app.sh` makes an ad-hoc signed app. People who
download it must allow it once in System Settings › Privacy & Security before it opens.

Releases are made on the maintainer's Mac, as Rift's are, because the two things that sign them
live only in its login keychain and never reach GitHub:

- **"Heron Signing"**, a self-signed code-signing certificate. Its designated requirement
  (`certificate leaf = H"…"`) is the same in every build, so the Keychain keeps Heron's access
  across updates; an ad-hoc signature changes with every build. A self-signed certificate has no
  Team ID, so `make-app.sh` signs with it without the hardened runtime: library validation refused
  Sparkle otherwise ("different Team IDs", 2026-11-26).
- **The Sparkle key** (account `heron`), which signs each release's DMG in the update feed.

After the release commit is pushed (so the pre-push gates ran on it) and its version is in
`Changelog.entries`, `scripts/release.sh 1.2.0` checks both are present, builds Heron.app and
`Heron.dmg` (Heron.app plus a link to Applications, mounted and checked), writes and signs
`appcast.xml`, tags the commit `v1.2.0`, publishes the GitHub release with both files, and downloads
them back to check them. `--dry-run` stops before the tag. The DMG keeps one name, so the
website's Download button (`releases/latest/download/Heron.dmg`) always gets the newest release; a
version with a suffix (`1.2.0-beta.1`) is published as a pre-release, which that link skips.
The Windows app has releases of its own, made by GitHub: push the tag `windows-v<version>` (the
newest version of `Changelog.entries`) on a commit of `main`. `.github/workflows/windows-release.yml`
runs `scripts/check.ps1`, makes `Heron-Windows.zip` with `scripts/package-windows.ps1`, publishes it
and downloads it back. The release is never "latest", because `Heron.dmg` and `appcast.xml` are read
from the latest release. So the website's Windows buttons name the version: change them in
`site/index.html` (two links and the note beside one) after each Windows release. The zip needs no
Visual C++ runtime: the script links it into `heron_core.dll` and checks that.

`.github/workflows/release.yml` is a build check only (run by hand): it builds the DMG with the
runners' Xcode and publishes nothing.

People who download Heron still allow it once in System Settings › Privacy & Security (no Developer
ID, so no notarization). Updates installed by Heron itself carry no quarantine flag, so that is
asked only for the first download. Back up the certificate and the Sparkle key (Keychain Access ›
export): a new key means copies on older releases can no longer verify updates.

With a Developer ID: `SIGN_ID="Developer ID Application: …" packaging/make-app.sh` (hardened
runtime on), then notarize with `xcrun notarytool submit … --wait` and `xcrun stapler staple`.

The app icon is drawn from code (`HeronShape`, `HeronMark`); regenerate it with
`swift run heron-snap --icon packaging/AppIcon.icns`.

## Learning Swift with this code

A reading order, each file small enough for one sitting:

1. `HeronCore/Models.swift`: structs, optionals, computed properties.
2. `HeronCore/Format.swift` and `Tests/HeronCoreTests/MathTests.swift`: pure functions and Swift
   Testing (`@Test`, `#expect`).
3. `HeronCore/CPUSampler.swift`: calling C APIs, pointers, `defer`, wrap-around arithmetic (`&-`).
4. `HeronCore/History.swift`: value types and `mutating`.
5. `HeronCore/Monitor.swift`: `@Observable`, `@MainActor`, timers, background queues (Swift 6
   strict concurrency).
6. `HeronUI/PopoverView.swift`, then `OverviewCards.swift` and `OverviewSections.swift`: SwiftUI
   layout, `@Environment`, `ForEach`.
7. `HeronUI/WindowShell.swift`, `SettingsView.swift` and `SettingsParts.swift` (one file per pane: `SettingsMenuBar`,
   `SettingsGeneral`, `SettingsAlerts`…): `@Bindable`, bindings, `Binding(get:set:)`, a custom
   sidebar, drag and drop.
8. `Heron/StatusBarController.swift`: AppKit interop (`NSStatusItem`, `NSPopover`,
   `NSHostingController`).

## More docs

| File | What it holds |
|---|---|
| [AGENTS.md](AGENTS.md) | Rules for changing the code: product rules, engineering rules, safety |
| [CLAUDE.md](CLAUDE.md) | Claude Code's entry point; imports AGENTS.md |
| [docs/tooling.md](docs/tooling.md) | Why each formatter and linter setting is what it is |
| [docs/workstreams/](docs/workstreams/) | Defect-class ledgers: every class, its rule, its guard, its instances (one-off sweep, audit and plan reports stay untracked) |
| [site/index.html](site/index.html) | The website; its images come from `heron-snap` through `scripts/site-images.sh` |
