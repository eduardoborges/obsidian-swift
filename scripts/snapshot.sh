#!/usr/bin/env bash
# Captures the app window in a known state, at the same 1240x800 size as the GPUI client.
# The app opens in the background and never takes focus, so it can run while you work.
# Usage: scripts/snapshot.sh <out.png> [note path] [editing|source|reading] [light|dark]
# OS_DRIVE replays edits before the capture (see App/Model/EditorDriver.swift) and prints the diff they left on disk.
# OS_VAULT opens another vault, which has to sit inside the app's container, or `none` for the empty state.
# OS_QUICK_OPEN=1 shows the quick switcher, OS_BACKLINKS=1 or 0 shows or hides the backlinks inspector,
# OS_SEARCH types a query in the sidebar search, OS_SORT sorts the file explorer (byModifiedTime, ...),
# OS_FILTER types in its filter, OS_SETTINGS=editor, files or appearance captures the Settings window on that tab,
# and OS_OPENING=1 runs the vault's Default file to open over the note given, as a launch does. OS_LAUNCH_LINK runs
# an obsidian-swift:// link as if it had launched the app. The font size starts from the vault's appearance.json or
# the default, and the zoom level at 0, unless OS_KEEP_FONT_SIZE=1 reads and keeps the ones the app stores for the
# vault, as it does for a vault opened by hand. OS_KEEP_FOLDS=1 does the same for the notes' folds, so a run can
# reopen a note the run before it folded.
# To capture from several worktrees at once, build each one with its own bundle identifier
# (xcodebuild ... PRODUCT_BUNDLE_IDENTIFIER=dev.obsidianswift.app.t1). Each build then has its own container and
# defaults, so two runs never share the vault copy or the window state.
set -euo pipefail

cd "$(dirname "$0")/.."
out="$1"
[[ "$out" = /* ]] || out="$PWD/$out"
note="${2:-}"
mode="${3:-editing}"
appearance="${4:-light}"

app="$PWD/build/DerivedData/Build/Products/Debug/ObsidianSwift.app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")"
container="$HOME/Library/Containers/$bundle_id/Data"
# Each run labels its yabai rule, so one run's cleanup leaves the rule another run still needs.
rule="obsidian-swift-snapshot-$$"
log="$(mktemp)"

app_pid() { pgrep -n -f "$app/Contents/MacOS/ObsidianSwift" || true; }

cleanup() {
  local pid
  pid="$(app_pid)"
  [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  if command -v yabai >/dev/null; then
    yabai -m rule --remove "$rule" >/dev/null 2>&1 || true
  fi
  rm -f "$log"
}
trap cleanup EXIT

# A temporary yabai rule keeps the window floating, since tiling would change its size.
if command -v yabai >/dev/null; then
  yabai -m rule --add label="$rule" app="^Obsidian ?Swift$" manage=off >/dev/null 2>&1 || true
fi

# The sandbox only lets the app read inside its container. The first launch creates it.
if [[ ! -d "$container" ]]; then
  open -g -n "$app"
  sleep 3
  kill "$(app_pid)" 2>/dev/null || true
  sleep 1
fi
rsync -a --delete Fixtures/SampleVault/ "$container/SampleVault/"

# Start from the default layout instead of whatever the last run left behind.
prefs="$container/Library/Preferences/$bundle_id"
defaults delete "$prefs" "NSSplitView Subview Frames main, SidebarNavigationSplitView" >/dev/null 2>&1 || true
defaults delete "$prefs" "NSWindow Frame main" >/dev/null 2>&1 || true

vault="${OS_VAULT:-$container/SampleVault}"

# Exceptions go to stderr, so they land in the same log.
open -g -n --stdout "$log" --stderr "$log" \
  --env OS_VAULT="$vault" --env OS_CONFLICT="${OS_CONFLICT:-}" --env OS_OPEN="$note" --env OS_MODE="$mode" \
  --env OS_APPEARANCE="$appearance" --env OS_EXPAND="${OS_EXPAND:-}" --env OS_DRIVE="${OS_DRIVE:-}" \
  --env OS_QUICK_OPEN="${OS_QUICK_OPEN:-}" --env OS_BACKLINKS="${OS_BACKLINKS:-}" --env OS_SEARCH="${OS_SEARCH:-}" \
  --env OS_SORT="${OS_SORT:-}" --env OS_FILTER="${OS_FILTER:-}" --env OS_SETTINGS="${OS_SETTINGS:-}" \
  --env OS_KEEP_FONT_SIZE="${OS_KEEP_FONT_SIZE:-}" --env OS_KEEP_FOLDS="${OS_KEEP_FOLDS:-}" \
  --env OS_OPENING="${OS_OPENING:-}" --env OS_LAUNCH_LINK="${OS_LAUNCH_LINK:-}" \
  --env OS_PRINT_WINDOW=1 \
  "$app"

for _ in $(seq 1 80); do
  window="$(sed -n 's/^window=//p' "$log")"
  [[ -n "$window" ]] && break
  sleep 0.25
done
[[ -n "${window:-}" ]] || { echo "the app never reported its window" >&2; cat "$log" >&2; exit 1; }

screencapture -o -x -l "$window" "$out"
grep '^drive=' "$log" || true
# Every file the edits touched, since a base edit changes notes other than the one open.
if [[ -n "${OS_DRIVE:-}${OS_OPENING:-}" && "$vault" != none ]]; then
  diff -r -x .DS_Store Fixtures/SampleVault "$vault" || true
fi
echo "$out"
