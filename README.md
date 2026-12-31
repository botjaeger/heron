<p align="center">
  <img src="docs/images/heron-logo.png" width="160" alt="Heron logo: a gauge on a midnight tile; its hub is a heron's head and its needle the coral beak">
</p>

<h1 align="center">Heron</h1>

<p align="center">Everything your Mac is doing, one glance away.<br>A menu bar system monitor for macOS on Apple silicon, and a taskbar one for Windows.</p>

<p align="center">
  macOS 14+ · Apple silicon · Swift 6 · MIT<br>
  <a href="https://botjaeger.github.io/heron/">Website</a> · <a href="https://github.com/botjaeger/heron/releases/latest">Download for Mac</a> · <a href="https://github.com/botjaeger/heron/releases/tag/windows-v1.7.1">Download for Windows</a>
</p>

Heron shows CPU, GPU, memory, disk, network, temperatures, fans, power and battery, plus your AI
plan limits, with alerts. One click on its menu bar item opens an overview of every section; rest
the pointer on a section and its detail panel opens beside it, with a history for each reading from
1 minute to 24 hours.

It is read-only: it never changes fan speeds or other hardware settings, so it needs no root helper.
It idles at about 1% CPU. Distributed outside the Mac App Store (it reads private APIs).

## Heron for Windows

For Windows 11, and Windows 10 from version 2004, on a 64-bit Intel or AMD PC: the same overview,
pages, charts, alerts and AI plan limits, from an icon beside the clock, with live readings on the
taskbar if you want them. It shows no temperatures, fans or memory pressure, because Windows gives no
safe reading of them. Extract `Heron-Windows.zip`, move the folder `Heron` to a place where it can
stay, and open `Heron.exe`. The app is not signed: if Windows stops it, choose More info, then Run
anyway. It checks for a new version once a day and installs it when you say, or on its own (Settings ›
Updates); version 1.7.1 and older cannot, so replace their folder by hand one last time. The rest of this page is about the Mac app.

## Features

- **One menu bar item.** The Heron icon alone by default, or any metrics you choose drawn inside
  it, each in its own style: labelled bars, percentages, graphs, gauges, temperatures, free space,
  fan speed, battery, AI limits. Labels beside their value or above it, monochrome or metric
  colours, three spacings, red when something runs hot, the CPU or GPU stays busy for a minute,
  the fans near full speed, memory or a disk runs short, or an AI limit runs low. Drag the items
  into your order in Settings › Menu Bar, which previews the item live on a light or dark bar.
- **Overview.** Every section as a card, in your order (drag to move); hide the ones you don't
  need. Top processes carry their app's icon. Each card names its part: the chip, the memory, the
  network, the drive. Several drives show at the same time, each with its free space; choose them for
  the overview and for the menu bar.
- **Detail panels.** Hover, click or use the arrow keys: the reading, its last 10 minutes, then
  the rows. Rest on a row with a history (or click it) and the history opens beside the panel,
  like a submenu.
- **History that stays.** The graphs keep their last 24 hours across restarts, updates and
  reinstalls; Settings › General › Clear History… clears them.
- **The Heron window.** Open Heron from the overview: a sidebar of pages, and a search that finds a
  page by what is on it. Overview says what matters right now, with a tile for every section. Each
  part of the Mac has its own page: its readings, a chart from 1 minute to 24 hours with the time
  under the pointer, and its details. AI Usage and every setting live there too: General (how often
  Heron reads: every 1 s, 2 s, 5 s or 1 min), Menu Bar, Alerts, AI Accounts and Updates.
- **Readings most monitors don't show.** Memory pressure as a percentage, the battery charge
  limit, the power adapter's watts, display power, CPU cluster clock speeds, bytes read and written
  since boot.
- **AI plan usage.** Claude, ChatGPT (Codex), OpenCode and Google Antigravity, the way
  [OpenUsage](https://github.com/robinebers/openusage) shows them: every account's limits, money
  and tokens; the limits you choose on the overview card and in the menu bar;
  pace marks; limit resets on a 30-day strip beside the panel, with when the week
  resets, when each free reset expires, what it would refill now and advice to use the week up before
  either date, spendable after a confirmation; warning and
  critical notifications. Sign in in the browser, with a device code, or borrow the sign-in Claude
  Code, Codex or the Antigravity CLI already has, read-only. `Heron usage --json` prints the last readings.
- **Alerts.** Notifications for heat, full disks, low battery and more, with a repeat limit;
  Settings › Alerts lists the last ones sent, in your local time.
- **Updates.** Checks once a day and marks its menu bar icon when a new version is out; installs
  it when you say, or on its own. Signed releases, a beta channel.

## Install

Requires macOS 14 or later on Apple silicon. Download `Heron.dmg` from the
[latest release](https://github.com/botjaeger/heron/releases/latest), open it and drag Heron to
Applications. It is not notarized, so the first time it opens, allow it in System Settings ›
Privacy & Security › Open Anyway.

Or build it: that needs Swift 6.2 (Xcode 26 or later, or the Swift toolchain).

```sh
packaging/install.sh      # builds and installs /Applications/Heron.app; a running copy reloads itself
```

Or run it without installing:

```sh
swift run Heron           # from Terminal (no .app bundle: no notifications or updates)
swift run heron-probe     # prints every reading once: the quickest way to see the samplers work
```

Open the folder in Xcode with `xed .` (Xcode reads `Package.swift` directly).

## Development

```sh
scripts/check.sh          # format, lint, site links, debug + release builds, tests, every screen as PNG
scripts/check.sh --fast   # format, lint, site links, debug build
scripts/check.sh --fix    # apply the formatter and SwiftLint's autofixes
scripts/install-hooks.sh  # pre-commit and pre-push hooks (in a git clone)
swift run heron-snap /tmp/snaps && scripts/site-images.sh /tmp/snaps   # the website's renders
```

- [docs.md](docs.md): architecture, where every number comes from, AI usage, checks, releases,
  and a reading order for learning Swift with this code.
- [AGENTS.md](AGENTS.md): the rules for changing the code, for people and coding agents alike.

## Privacy

Heron reads your Mac's sensors; the readings never leave it. It goes online only for: a check for
a new version once a day (Sparkle, reading the release feed on GitHub; Settings › Updates turns it
off), AI usage (only the providers' own endpoints, once you add an account), and your public IP when
you ask for it. Heron's own sign-ins stay in your Keychain.

## Licence

MIT © 2026 botjaeger. The AI usage endpoints, sign-in flows and ranking rules follow
[OpenUsage](https://github.com/robinebers/openusage) (MIT). Not made or endorsed by Apple.
