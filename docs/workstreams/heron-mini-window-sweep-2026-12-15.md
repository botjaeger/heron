# Sweep: Heron mini window — 2026-12-15

Sweeping: the mini window — "pick metrics as a small window; full width and half width; drag and drop to reorder".

**Verdict:** swept and fixed 8 issues (6 classes, 5 already in the ledger), 0 open. Gates skipped at the user's word; targeted suites only.

## Classes

| Class | Rule | Guard | Sites checked | Fixed |
|---|---|---|---|---|
| A view per data point (ledger) | A chart draws in one `Canvas`, never more bars than fit | `UserSystemBarsDownsampleTests` (existing); `MiniBars` now one `Canvas`, ≤ width/3 bars | `MiniBars` | 1 |
| One reading, two sources (ledger) | A graph is the history of the very value shown | `MiniWindowTests.aTileTurnsRedWithItsMenuBarItem` (red rule), source read | temperature tile (hottest vs CPU/GPU/SSD), every tile's value vs `MenuBarSegment` | 1 |
| Last section counted, not drawn (ledger) | Remove counts drawn tiles; empty window says so | `MiniWindowTests.editsAreKeptAndTheLastTileStays` (stored), source | remove button, context menu | 2 |
| Work retried every sample (ledger) | Per-sample steps compare first | `SweepCGuardTests.perSampleStepsCompareWithWhatWasAsked` extended to `mini.privacy` / `mini.apply()` and the controller's compare | `applySettings` | guard extended |
| A size taken from a screen once (ledger) | A window placed from `visibleFrame` follows display changes | `SweepCGuardTests.screenSizesFollowDisplayChanges` (caught it) | `MiniWindowController` | 1 |
| Drag moves the window | While editing, a tile drag reorders, never moves the window | source (`isMovableByWindowBackground = !editing`) | `MiniPanel` | 1 |

Negative control: `aTileTurnsRedWithItsMenuBarItem` with the CPU tile's `isWarning: false` — see Gates.

## Baseline and scope

main @ 2f21f8b, uncommitted: `Sources/HeronUI/MiniWindow.swift`, `Sources/Heron/MiniWindowController.swift`, AppSettings, AppMenu, PopoverView, SettingsView/Parts, AppDelegate, StatusBarController, heron-snap, tests, README, AGENTS.md, ledger. Model: Opus 5.5, inline (small target).

## Issues

- P2 Defect (source): temperature tile drew the hottest sensor's history under a CPU/GPU/SSD value. Fixed: CPU uses `cpuTemperature`, GPU/SSD draw a bar.
- P2 Gap (source): the last drawn tile could be removed while a never-drawn tile (Battery on a desktop) counted. Fixed: count drawn tiles; empty window explains Edit.
- P2 Defect (render): one half tile left a 300 pt window with an empty column. Fixed: narrow width, title gives way.
- P2 Defect (source): drag in Edit could move the window. Fixed.
- P2 Reliability (guard): a window saved on a removed display stayed off screen. Fixed: screen-change observer brings it back.
- P3 Structure: `MiniBars` a view per bar. Fixed: one `Canvas`.
- P3 Tests: grid test through `NSHostingView` measured wrong; replaced by the pure `MiniGrid.rows`.
- P3 Guard: per-sample guard did not know the mini window. Extended.

## Coverage

| # | Lens | Coverage |
|---|---|---|
| 1 | Journey walk | heron-snap renders: default, editing, one tile, every metric, light and dark, looked at. Open/close/click-to-panel/drag not driven on screen (smoke skipped at the user's word). |
| 2 | Real devices | N/A: macOS app, no phones or browsers. |
| 3 | Phone geometry | N/A as phones; window widths checked: 300 pt, narrow 150 pt, 9 tiles. |
| 4 | Server logic & races | N/A: no server. Rapid edits are synchronous settings writes. |
| 5 | Security & tokens | N/A: no tokens; Privacy Mode applies `setPrivate` to the window. |
| 6 | Data lifecycle & storage | Stored tiles cleaned (dupes, empty), reset covers both keys, survives relaunch (`MiniWindowTests`). |
| 7 | Offline, queue & recovery | Missing readings: tile left out; awaiting readings: size kept, no number; display removed: window returns. |
| 8 | Every theme & host | Light and dark renders; palette colours only (`PaletteOnlyColoursTests`). |
| 9 | Roles × widths × dialogs | One role; widths above; context menu on each tile. |
| 10 | Line-by-line review | Whole diff read; drag/move conflict and screen class found here. |
| 11 | Fit with the rest | Right-click menu, Settings › General + search terms, README, AGENTS.md, ledger, canvas mockups (MiniWindow, SettingsGeneral). Changelog: no version yet. |
| 12 | Accessibility, speed, long runs | Tiles labelled with value, Move earlier/later actions, icon button labels and help; closed window releases its SwiftUI tree; one `Canvas` per graph. |

## Gates

Skipped at the user's word. Ran: `swift build` (0 errors), `swift run heron-snap` (mini renders), targeted `swift test --filter "MiniWindowTests|StatusMenuTests|SweepCGuard|UpdateStateTests"` 20 tests in 4 suites passed; the wider filtered run (64 tests in 27 suites) failed only on the old grid test, since replaced. Negative control: CPU tile `isWarning: false` → `aTileTurnsRedWithItsMenuBarItem` failed; file restored byte for byte from a copy.

## Not verified

- Drag and drop, first-click behaviour in the non-activating panel, frame autosave and the popover opening from a tile: need the app on screen (smoke/install skipped).

## Assumptions

- No ⌥⌘M shortcut (mockup line dropped): a second global shortcut needs its own setting.
- A tile click opens the popover with that panel, not a panel beside the mini window.
- The canvas version 1797301730-da13 landed between my two publishes; my second publish replaced `project/MiniWindow.dc.html` as a whole.
