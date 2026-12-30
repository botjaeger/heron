# Heron for Windows

The app runs on Windows 11, and its logic tests pass on a Mac too. How it is
built: `docs.md` › Windows and the shared core.

## Start on a Windows 11 PC

Install [Rust](https://rustup.rs), its C++ build tools and the
[.NET 10 SDK](https://dotnet.microsoft.com/download). Then, in the folder of the repo:

```powershell
cargo build --release --manifest-path core/Cargo.toml
dotnet run --project windows/probe
dotnet run --project windows/app
scripts/check.ps1
```

`dotnet run --project windows/snap` draws every screen to `snapshots/windows`, with no window on the screen.

Compare the output of the probe with Task Manager first (`windows/probe/README.md`). The app compiles the same code.

## Check list for the first run

1. `cargo build --release`, then `dotnet run --project windows/app`: it builds and starts. Without the library, the error says how to make it.
2. The built folder starts on a PC with no .NET.
3. A second start opens the first copy.
4. The taskbar icon at 100, 150 and 200%, and after a restart of Explorer.
5. Left click, right click and the keyboard on the icon, and the same clicks on the strip. The strip beside the tray after each item is turned on, with many apps open, with an app that fills the screen, and with a taskbar that hides. On the Taskbar page: drag an item, and Alt+↑ and Alt+↓.
6. The overview: hover, ↑ ↓ → Return, Escape, a click outside. The charts and tiles of the window under the pointer, also with the animation effects of Windows off. The search (Ctrl+F): ↑ ↓, Return and a click on a result. Edit on the Overview page: drag a tile, Alt+↑ and Alt+↓, and the check marks. The button that hides the sidebar, and the window moves by its title bar.
7. The overview is not in Alt+Tab.
8. Two screens, and the taskbar at each edge where Windows permits it.
9. A theme change and high contrast while Heron runs.
10. A notification, and a click on it.
11. Sign in to each provider. A secret above 2,560 bytes comes back after a restart.
12. A borrowed Claude Code and Codex sign-in: the files of the CLI do not change.
13. Privacy Mode in a screen recording.
14. The keyboard shortcut, also one that another app has.
15. Start with Windows.
16. The history after a sign-out of Windows.
17. Narrator, idle CPU in the tray, and a scroll through 100 accounts. Compare each reading with Task Manager.
