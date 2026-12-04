#!/usr/bin/env bash
# Capture the demo reel's frames (dev only): each scene is played by the app itself (PE_DEMO, see
# app/Sources/PhotoEditor/DemoCapture.swift) on a throwaway library of the CC0 samples, and saved as
# demo/public/frames/<scene>/frame_NNN.png plus timeline.json. Then `cd demo && npm run render`.
# Needs the samples (scripts/fetch-samples.sh). Record on a quiet machine: frames wait for each render.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"

APP=app/build/PhotoEditor.app
PE=target/release/pe
OUT=demo/public/frames
WORK=$(mktemp -d)
LIB=$WORK/demo.pecat
trap 'rm -rf "$WORK"' EXIT

cargo build --release -q -p pe-cli 2>/dev/null
app/build.sh >/dev/null 2>&1

# The app may not read ~/Documents without a privacy prompt (each build is a new ad-hoc signature), so
# the samples and saved answers are copied to the temp folder.
mkdir -p "$WORK/raw" && cp fixtures/raw/* "$WORK/raw/"
cp scripts/fixtures/assist-river.json scripts/fixtures/assist-river-try.json "$WORK/"
"$PE" new "$LIB" >/dev/null
"$PE" import "$LIB" "$WORK/raw" >/dev/null 2>&1
db=$LIB/catalog.sqlite
sqlite3 "$db" <<'SQL'
UPDATE images SET rating = 5, flag = 1, label = 'green' WHERE file_id = (SELECT id FROM files WHERE name = 'Leica-Q_Typ_116.dng');
UPDATE images SET rating = 4, flag = 1 WHERE file_id = (SELECT id FROM files WHERE name = 'Pentax-K-1.pef');
UPDATE images SET rating = 4, label = 'blue' WHERE file_id = (SELECT id FROM files WHERE name = 'Ricoh-GR_III.dng');
UPDATE images SET rating = 3 WHERE file_id = (SELECT id FROM files WHERE name = 'Fujifilm-X-Pro2-uncompressed.raf');
UPDATE images SET rating = 3, label = 'red' WHERE file_id = (SELECT id FROM files WHERE name = 'Nikon-D750.nef');
UPDATE images SET rating = 2, label = 'yellow' WHERE file_id = (SELECT id FROM files WHERE name = 'Fujifilm-X-T3.raf');
SQL
index_of() {
  sqlite3 "$db" "select f.name from images i join files f on f.id = i.file_id
                 where i.master_id is null and (i.stack_id is null or i.stack_position = 0) order by i.capture_time" \
    | grep -n -x "$1" | cut -d: -f1 | awk '{ print $1 - 1 }'
}
HERO=$(index_of Leica-Q_Typ_116.dng); RIVER=$(index_of Pentax-K-1.pef); TOY=$(index_of Fujifilm-X-T3.raf)

# `scripts/capture-demo.sh mask split` re-takes only those scenes.
WANT=" $* "
run() { # scene, then env pairs
  local scene=$1; shift
  if [[ "$WANT" != "  " && "$WANT" != *" $scene "* ]]; then return; fi
  rm -rf "${OUT:?}/$scene" && mkdir -p "$OUT/$scene"
  local args=()
  for e in PE_CATALOG="$LIB" PE_WINDOW_SIZE=1280x800 "$@"; do args+=(--env "$e"); done
  open -n -W "${args[@]}" "$APP"
  echo "  $scene: $(ls "$OUT/$scene" | grep -c png) frames"
}

echo "warming previews and analysis…"
open -n -W --env PE_CATALOG="$LIB" --env PE_WINDOW_SIZE=1280x800 --env PE_SNAPSHOT="$WORK/warm.png" --env PE_SNAPSHOT_DELAY=45 "$APP"

echo "scenes:"
run library  PE_START_INDEX="$HERO" PE_SNAPSHOT="$PWD/$OUT/library/frame_000.png" PE_SNAPSHOT_DELAY=8
run exposure PE_START_MODE=develop PE_START_INDEX="$HERO" PE_DEMO=exposure PE_SNAPSHOT_FRAMES="$PWD/$OUT/exposure"
run split    PE_START_MODE=develop PE_START_INDEX="$RIVER" PE_DEMO=split PE_SNAPSHOT_FRAMES="$PWD/$OUT/split"
run assist   PE_START_MODE=develop PE_START_INDEX="$RIVER" PE_DEMO=assist PE_SNAPSHOT_FRAMES="$PWD/$OUT/assist" \
  PE_DEMO_ANSWER="$WORK/assist-river.json" PE_DEMO_TRY="$WORK/assist-river-try.json"
run mask     PE_START_MODE=develop PE_START_INDEX="$HERO" PE_DEMO=mask PE_SNAPSHOT_FRAMES="$PWD/$OUT/mask"
# Presets: from a folder you name (never a path written here), e.g. DEMO_PRESETS=~/my-presets, with two of
# their names in DEMO_PRESET_NAMES ("A,B": hover A, then hover and apply B). Skipped when unset.
if [[ -n "${DEMO_PRESETS:-}" ]]; then
  mkdir -p "$WORK/presets" && cp "$DEMO_PRESETS"/*.xmp "$WORK/presets/" 2>/dev/null || true
  for f in "$WORK"/presets/*.xmp; do "$PE" presets "$LIB" --import "$f" >/dev/null; done
  run presets PE_START_MODE=develop PE_START_INDEX="$HERO" PE_DEMO=presets PE_SNAPSHOT_FRAMES="$PWD/$OUT/presets" \
    PE_PANEL_SECTIONS=Presets PE_PANEL_SCROLL=Presets PE_PRESET_FOLDERS="${DEMO_PRESET_FOLDER:-}" PE_DEMO_PRESETS="${DEMO_PRESET_NAMES:-}"
fi
run lineup   PE_START_MODE=lineup PE_LINEUP_COUNT=4 PE_SNAPSHOT="$PWD/$OUT/lineup/frame_000.png" PE_SNAPSHOT_DELAY=10
echo "frames in $OUT"
