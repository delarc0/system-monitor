# System Monitor

Track CPU, GPU and memory in your Mac’s menu bar. Click to see which apps are busiest, how much disk space is left and what’s moving over the network. Weekly Claude Code and Codex limits appear automatically when available.

[**Download for Mac**](https://github.com/delarc0/system-monitor/releases/latest) · [Install with Homebrew](#install) · [Watch the 12-second demo](https://delarc0.github.io/system-monitor/) · [Build from source](#build-from-source)

<picture>
  <source media="(max-width: 680px)" srcset="docs/system-monitor-mobile.png">
  <img src="docs/system-monitor.png" alt="System Monitor on a Mac. The GPU is at 92%. Blender leads on CPU, while Python uses more memory.">
</picture>

## Reading the panel

The CPU graph and app list both use the whole Mac as 100%. In the screenshot, Blender uses 38.1% of the Mac’s CPU.

Hover over the **CPU** label or a CPU process row for a breakdown that adds up to 100%. It shows the three busiest apps in your account, **Other processes** (including system services and apps outside the top three) and **Idle**.

- Each orange bar covers a two-second sample. Move the pointer over a graph to read CPU, GPU and memory at the same instant. Move away to see the latest numbers.
- Click the **CPU** or **Memory** row to rank your three busiest apps. You can also use the menu next to **My processes**. Helpers count toward their parent app. Click an app to open Activity Monitor, or right-click it to reveal it in Finder.
- Hover over **Memory** for capacity and swap. The memory colour in the menu bar follows macOS memory pressure.
- The Memory list ranks apps by the memory macOS charges to each app and its helpers, including compressed memory. The graph shows usage across the whole Mac, so the three app totals can differ from it.
- Choose **Disk & network** for free space, disk activity and network history. Downloads run above the line and uploads below it. A disk warning appears below 10% free space.
- Click the weekly meters for reset dates. The fill shows how much you’ve used. Each tick marks how much of that week has passed. A meter appears only when there’s a reading.
- Open the **…** menu for Settings, update checks and Quit.

## Install

System Monitor runs on Apple silicon and Intel Macs with macOS 14 or later. Install the signed, notarized app with [Homebrew](https://github.com/delarc0/homebrew-tap) using one command.

```sh
brew install --cask delarc0/tap/system-monitor
```

Or download the ZIP from [Releases](https://github.com/delarc0/system-monitor/releases/latest), unzip it and drag System Monitor into Applications.

Open System Monitor from Applications. The readings appear in the menu bar, with no Dock icon. Choose which readings to show and whether to launch at login in **Settings**. GPU usage requires Apple silicon.

## Build from source

Building from source requires Xcode 26 or newer. On older systems, use the [signed download](https://github.com/delarc0/system-monitor/releases/latest) for macOS 14 and later. From the repository root, run the command below. It uses Homebrew to install XcodeGen if needed, builds the app and replaces any existing copy in `/Applications`.

```sh
./install.sh
```

[Installation guide](AGENTS.md) · [Architecture and tests](CLAUDE.md) · [Release process](distribution/README.md)

## Weekly limits and privacy

System readings stay on your Mac. System Monitor checks for updates through Sparkle. It reads process counters directly from macOS while the panel is open.

**Codex** writes usage events to local session files. System Monitor checks `$CODEX_HOME/sessions` (usually `~/.codex/sessions`) every 30 seconds and when you open the panel. It looks in today’s folder and the preceding seven days, checking up to four recently modified files. It reads at most the last 64 KiB of each new or changed file. Those files can also contain conversations. System Monitor keeps only the weekly reading and file metadata in memory. It never saves or sends session text, opens Codex credentials or starts a Codex process.

The reading belongs to the most recent local session that reported a weekly limit. If you switch accounts or use Codex on another device, the reading can lag until the next local update. After an hour it dims in the menu bar. It disappears at reset or after 24 hours, whichever comes first. The session format is undocumented, so you may see no meter on some versions.

**Claude Code** saves a usage reading in `~/.claude.json`. System Monitor checks it on the same schedule. **Allow Claude Code CLI fallback** is off by default. If you turn it on in Settings, System Monitor can run `claude -p /usage` when the saved reading is missing or at least 15 minutes old. The command uses the network. It runs at most once every 30 minutes in the background, or every five minutes with the panel open.

The reading expires at the weekly reset or when you switch accounts. Without a reset time it expires after an hour. Both formats are undocumented. Claude stays hidden in the menu bar and panel until a reading is available. A reported 0% still appears.

[MIT license](LICENSE) · [LAB37](https://github.com/LAB37-Media)
