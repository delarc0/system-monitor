#!/usr/bin/env bash
#
# System Monitor installer: builds from source and installs to /Applications.
# Building from source needs Xcode 26 or newer. No Apple Developer account needed.
#
#   ./install.sh
#
# Local installs use an optimized ad-hoc build. Distribution uses release.sh.

set -euo pipefail

cd "$(dirname "$0")"

BOLD=$'\033[1m'; GREEN=$'\033[32m'; RED=$'\033[31m'; RST=$'\033[0m'
step() { printf "%s==>%s %s\n" "$GREEN$BOLD" "$RST" "$1"; }
die()  { printf "%sx  %s%s\n" "$RED" "$1" "$RST" >&2; exit 1; }

APP_NAME="System Monitor.app"
DEST="/Applications/$APP_NAME"

# --- Preflight ---------------------------------------------------------------

step "Checking prerequisites"

os_major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$os_major" -ge 14 ] 2>/dev/null \
  || die "System Monitor requires macOS 14 or later. This Mac is $(sw_vers -productVersion)."

xcode_major="$(xcodebuild -version 2>/dev/null | awk -F '[ .]' '/^Xcode / {print $2}')" || xcode_major=""
[ "$xcode_major" -ge 26 ] 2>/dev/null || die "Building from source requires Xcode 26 or newer.
   Select a compatible Xcode or download the signed app for macOS 14 and later:
   https://github.com/delarc0/system-monitor/releases/latest"

if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    step "Installing xcodegen via Homebrew"
    brew install xcodegen
  else
    die "xcodegen is required and Homebrew was not found.
   Install Homebrew from https://brew.sh then run:  brew install xcodegen"
  fi
fi

# --- Build -------------------------------------------------------------------

step "Generating Xcode project"
xcodegen generate >/dev/null

step "Building (first build fetches Sparkle via SPM, so give it a minute)"
# Release normally uses a team identity for cloud signing. Local ad-hoc
# signing also needs library validation off so Sparkle can load.
LOG="$(mktemp -t system-monitor-build)"
xcodebuild -project SystemMonitor.xcodeproj -scheme SystemMonitor \
  -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Automatic ENABLE_HARDENED_RUNTIME=NO build >"$LOG" 2>&1 \
  || { tail -25 "$LOG"; die "Build failed. Full log: $LOG"; }

APP="build/Build/Products/Release/$APP_NAME"
[ -d "$APP" ] || die "Build reported success but $APP is missing."

# Stage on the destination volume so a failed copy leaves the installed app running.
step "Installing to /Applications"
if [ -e "$DEST" ] && [ "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist")" != "se.lab37.systemmonitor.mac" ]; then
  die "A different app already occupies $DEST."
fi
STAGE="$(mktemp -d "/Applications/.system-monitor.XXXXXX")"
trap 'if [ ! -e "$STAGE/previous.app" ]; then rm -rf "$STAGE"; fi' EXIT
ditto "$APP" "$STAGE/$APP_NAME"
codesign --verify --deep --strict "$STAGE/$APP_NAME" || die "The staged signature did not verify."

# Match only the installed executable. Keep test hosts and other copies running.
PATTERN='^/Applications/System Monitor[.]app/Contents/MacOS/System Monitor( |$)'
if pgrep -f "$PATTERN" >/dev/null; then
  pkill -TERM -f "$PATTERN"
  for _ in {1..50}; do
    pgrep -f "$PATTERN" >/dev/null || break
    sleep 0.1
  done
  if pgrep -f "$PATTERN" >/dev/null; then die "The installed app is still running."; fi
fi
if [ -e "$DEST" ]; then mv "$DEST" "$STAGE/previous.app"; fi

step "Launching"
if mv "$STAGE/$APP_NAME" "$DEST" && open -n "$DEST" && sleep 1 && pgrep -f "$PATTERN" >/dev/null; then
  rm -rf "$STAGE/previous.app"
else
  if [ -e "$DEST" ]; then mv "$DEST" "$STAGE/failed.app"; fi
  if [ -e "$STAGE/previous.app" ]; then
    mv "$STAGE/previous.app" "$DEST"
    open "$DEST" || die "Restored the previous app, but it could not be opened."
  fi
  die "The new build failed to launch."
fi

printf "\n%sInstalled.%s System Monitor is in your menu bar (a coloured CPU %%).\n" "$GREEN$BOLD" "$RST"
printf "  Click it for the panel. Open Settings from the … menu.\n"
printf "  Turn on %sLaunch at login%s in Settings if you want it back after a reboot.\n" "$BOLD" "$RST"

