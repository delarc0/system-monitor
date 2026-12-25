# System Monitor

Track CPU, GPU and memory in your Mac’s menu bar. Click to see which apps are busiest, how much disk space is left and what’s moving over the network. Claude Code users also get a weekly usage meter.

[**Download for Mac**](https://github.com/delarc0/system-monitor/releases/latest) · macOS 14 or later · Apple Silicon and Intel · [Build from source](#build-from-source)

<picture>
  <source media="(max-width: 680px)" srcset="docs/system-monitor-mobile.png">
  <img src="docs/system-monitor.png" alt="System Monitor on a Mac. The GPU is at 92%. Blender leads on CPU, while Python uses more memory.">
</picture>

*The screenshot shows the build from `main`. The signed 0.5.1 download has the earlier panel.*

## Reading the panel

Blender is at 685% CPU while the Mac is at 57%. In the process list, 100% means one logical core. The top graph measures the whole Mac.

- Move the pointer over the graph to compare CPU, GPU and memory at the same moment in the last two minutes. The large numbers stay live.
- Click **CPU** or **Memory** to sort the five busiest apps. Helpers count toward their parent app. Click a row to open Activity Monitor, or right-click an app to reveal it in Finder.
- The memory colour in the menu bar follows macOS memory pressure. Disk space turns red below 10% free. In the network graph, downloads run above the line and uploads below it.
- On the Claude Code bar, the fill shows usage and the tick marks time. In the screenshot, 58% of the allowance is gone with 28% of the week elapsed.

## Install

Download the ZIP from [Releases](https://github.com/delarc0/system-monitor/releases/latest), unzip it and drag System Monitor into Applications. Launch it from there. The readings appear in the menu bar, with no Dock icon.

Choose which readings to show and whether to launch at login in **Settings**. GPU usage is unavailable on Intel Macs with a discrete GPU.

## Build from source

With Xcode installed, run the following from the repository root. The script uses Homebrew to install XcodeGen if needed, builds the app and replaces any existing copy in `/Applications`.

```sh
./install.sh
```

[Installation guide](AGENTS.md) · [Architecture and tests](CLAUDE.md) · [Release process](distribution/README.md)

## Claude Code and privacy

System readings stay on your Mac. System Monitor checks for updates through Sparkle. It only samples processes while the panel is open.

System Monitor checks the usage reading in `~/.claude.json` every 30 seconds. When the reading is missing or more than 15 minutes old, it can run `claude -p /usage`, which uses the network. It tries at most once every 30 minutes in the background, or every five minutes with the panel open.

The reading expires at the weekly reset or when you switch accounts. Without a reset time it expires after an hour. Both sources are undocumented. If both fail, the panel shows “No data”. If the command is missing too, the section disappears.

[LAB37](https://github.com/LAB37-Media)
