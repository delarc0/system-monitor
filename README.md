# System Monitor

Track CPU, GPU and memory in your Mac’s menu bar. Click to see which apps are busiest, how much disk space is left and what’s moving over the network. Weekly Claude Code and Codex limits appear automatically when available.

[**Download for Mac**](https://github.com/delarc0/system-monitor/releases/latest) · macOS 14 or later · Apple Silicon and Intel · [Build from source](#build-from-source)

<picture>
  <source media="(max-width: 680px)" srcset="docs/system-monitor-mobile.png">
  <img src="docs/system-monitor.png" alt="System Monitor on a Mac. The GPU is at 92%. Blender leads on CPU, while Python uses more memory.">
</picture>

## Reading the panel

Blender is at 685% CPU while the Mac is at 57%. In the process list, 100% means one logical core. The top graph measures the whole Mac.

- Move the pointer over the graph to compare CPU, GPU and memory at the same moment in the last two minutes. The large numbers stay live.
- Click **CPU** or **Memory** to rank the top five processes under your account. Helpers count toward their parent app. Click **My processes** or a row to open Activity Monitor for system services and other users. Right-click an app to reveal it in Finder.
- The memory colour in the menu bar follows macOS memory pressure. Disk space turns red below 10% free. In the network graph, downloads run above the line and uploads below it.
- The Claude Code and Codex bars each follow their own reset date. The fill shows how much you’ve used. The tick marks how much of that week has passed.

## Install

Download the ZIP from [Releases](https://github.com/delarc0/system-monitor/releases/latest), unzip it and drag System Monitor into Applications. Launch it from there. The readings appear in the menu bar, with no Dock icon.

Choose which readings to show and whether to launch at login in **Settings**. GPU usage is unavailable on Intel Macs with a discrete GPU.

## Build from source

With Xcode installed, run the following from the repository root. The script uses Homebrew to install XcodeGen if needed, builds the app and replaces any existing copy in `/Applications`.

```sh
./install.sh
```

[Installation guide](AGENTS.md) · [Architecture and tests](CLAUDE.md) · [Release process](distribution/README.md)

## Weekly limits and privacy

System readings stay on your Mac. System Monitor checks for updates through Sparkle. It reads process counters directly from macOS while the panel is open.

**Codex** writes usage events to local session files. System Monitor checks `$CODEX_HOME/sessions` (usually `~/.codex/sessions`) every 30 seconds and when you open the panel. It looks in today’s folder and the preceding seven days, checking up to four recently modified files. It reads at most the last 64 KiB of each new or changed file. Those files can also contain conversations. System Monitor keeps only the weekly reading and file metadata in memory. It never saves or sends session text, opens Codex credentials or starts a Codex process.

The reading belongs to the most recent local session that reported a weekly limit. If you switch accounts or use Codex on another device, the reading can lag until the next local update. After an hour it dims in the menu bar. It disappears at reset or after 24 hours, whichever comes first. The session format is undocumented, so you may see no meter on some versions.

**Claude Code** saves a usage reading in `~/.claude.json`. System Monitor checks it on the same schedule. **Allow Claude Code CLI fallback** is off by default. If you turn it on in Settings, System Monitor can run `claude -p /usage` when the saved reading is missing or at least 15 minutes old. The command uses the network. It runs at most once every 30 minutes in the background, or every five minutes with the panel open.

The reading expires at the weekly reset or when you switch accounts. Without a reset time it expires after an hour. Both formats are undocumented. If no reading is available, the panel shows “No data” when Claude Code is installed and hides the section otherwise.

[MIT license](LICENSE) · [LAB37](https://github.com/LAB37-Media)
