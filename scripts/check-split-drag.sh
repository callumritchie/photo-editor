#!/usr/bin/env bash
# Regression check: dragging the split divider's handle moves it, and the divider redraws where it was dropped.
# Real mouse events are sent inside the app (PE_TEST_SPLIT_DRAG), in several states that put overlays over
# the photo. Needs the CC0 samples (scripts/fetch-samples.sh) and a built app (app/build.sh).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
APP=app/build/PhotoEditor.app
PE=target/release/pe
WORK=$(mktemp -d)
LIB=$WORK/check.pecat
trap 'rm -rf "$WORK"' EXIT
cargo build --release -q -p pe-cli 2>/dev/null
# The app may not read ~/Documents without a privacy prompt (each build is a new ad-hoc signature), so the
# samples are copied to the temp folder first.
mkdir -p "$WORK/raw" && cp fixtures/raw/* "$WORK/raw/"
"$PE" new "$LIB" >/dev/null
"$PE" import "$LIB" "$WORK/raw" >/dev/null 2>&1
IDX=$(sqlite3 "$LIB/catalog.sqlite" "select f.name from images i join files f on f.id = i.file_id
      where i.master_id is null and (i.stack_id is null or i.stack_position = 0) order by i.capture_time" \
      | grep -n -x Pentax-K-1.pef | cut -d: -f1)
IDX=$((IDX - 1))
# The app may not read ~/Documents without a privacy prompt, so the saved answer goes in the temp folder.
FIXTURE=$WORK/assist-river.json
cp scripts/fixtures/assist-river.json "$FIXTURE"
# Warm up: open the photo once so its preview is cached (a saved answer only shows on a rendered photo).
open -n -W --env PE_CATALOG="$LIB" --env PE_WINDOW_SIZE=1280x800 --env PE_START_MODE=develop --env PE_START_INDEX="$IDX" \
  --env PE_SNAPSHOT="$WORK/warm.png" --env PE_SNAPSHOT_DELAY=20 "$APP"

fail=0
check() { # name, target, then extra env pairs
  local name=$1 to=$2; shift 2
  local out=$WORK/$name.txt args=()
  for e in PE_CATALOG="$LIB" PE_WINDOW_SIZE=1280x800 PE_START_MODE=develop PE_START_INDEX="$IDX" \
           PE_TEST_SPLIT_DRAG="0.5,$to" PE_PERF_OUT="$out" PE_SNAPSHOT="$WORK/$name.png" PE_SNAPSHOT_DELAY=25 "$@"; do
    args+=(--env "$e")
  done
  open -n -W "${args[@]}" "$APP"
  local got; got=$(cat "$out" 2>/dev/null || echo "no result")
  if [[ "$got" == "splitX $to rendered $to"* ]]; then echo "ok    $name: $got"; else echo "FAIL  $name: $got (want $to)"; fail=1; fi
}
check plain     0.200 PE_COMPARE=split
check answer    0.800 PE_ASSIST_FIXTURE="$FIXTURE"
check note-open 0.300 PE_ASSIST_FIXTURE="$FIXTURE" PE_MARKER_OPEN=1
# The Object selection snaps on device for a few seconds first (a drag during it is interrupted).
check selection 0.700 PE_ASSIST_FIXTURE="$FIXTURE" PE_ASSIST_SELECT=0.55,0.35,0.85,0.7 PE_TEST_SETTLE=6
exit $fail
