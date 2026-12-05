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
# DEMO_EXTRA=<folder>: extra photos for the culling and match scenes (openly licensed, kept out of git,
# credited on the end card), e.g. demo/local-photos.
if [[ -n "${DEMO_EXTRA:-}" ]]; then cp "$DEMO_EXTRA"/*.jpg "$WORK/raw/"; fi
cp scripts/fixtures/demo-*.json "$WORK/"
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
# Pexels strips capture times, so the portraits (one studio session) get times a few seconds apart, in
# shot order, so Find Similar Shots can group them. Added metadata, in this throwaway library only.
if [[ -n "${DEMO_EXTRA:-}" ]]; then
  sqlite3 "$db" "UPDATE images SET capture_time = strftime('%Y-%m-%dT%H:%M:%S', '2020-12-14 15:00:00', '+' || (((SELECT CAST(substr(f.name, 18, 7) AS INTEGER) FROM files f WHERE f.id = images.file_id) - 6651650) * 4) || ' seconds') WHERE file_id IN (SELECT id FROM files WHERE name LIKE 'pexels-cottonbro-%')"
fi
index_of() {
  sqlite3 "$db" "select f.name from images i join files f on f.id = i.file_id
                 where i.master_id is null and (i.stack_id is null or i.stack_position = 0) order by i.capture_time" \
    | grep -n -x "$1" | cut -d: -f1 | awk '{ print $1 - 1 }'
}
# The selection portrait: one of the DEMO_EXTRA photos, with the drag box (fractions of the photo).
PORTRAIT=${PORTRAIT:-pexels-cottonbro-6651660.jpg}
PORTRAIT_BOX=${PORTRAIT_BOX:-0.12,0.08,0.88,0.98}
PORTRAIT_PART_PROMPT=${PORTRAIT_PART_PROMPT:-a little more colour on the lips}
HERO=$(index_of Leica-Q_Typ_116.dng); RIVER=$(index_of Pentax-K-1.pef); TOY=$(index_of Fujifilm-X-T3.raf)

# `scripts/capture-demo.sh thread select` re-takes only those scenes.
WANT=" $* "
run() { # scene, then env pairs
  local scene=$1; shift
  if [[ "$WANT" != "  " && "$WANT" != *" $scene "* ]]; then return; fi
  rm -rf "${OUT:?}/$scene" && mkdir -p "$OUT/$scene"
  local args=()
  local cat="$LIB"
  for e in "$@"; do [[ $e == PE_CATALOG=* ]] && cat=${e#PE_CATALOG=}; done
  args+=(--env "PE_CATALOG=$cat" --env PE_WINDOW_SIZE=1280x800)
  for e in "$@"; do [[ $e == PE_CATALOG=* ]] || args+=(--env "$e"); done
  open -n -W "${args[@]}" "$APP"
  echo "  $scene: $(ls "$OUT/$scene" | grep -c png) frames"
}

echo "warming previews and analysis…"
open -n -W --env PE_CATALOG="$LIB" --env PE_WINDOW_SIZE=1280x800 --env PE_SNAPSHOT="$WORK/warm.png" --env PE_SNAPSHOT_DELAY=70 "$APP"

# A second library for Auto (my style): two virtual copies of every raw but the target photo
# (STYLE_TARGET, and any twin of it), each given one consistent look, so the style it learns is plain
# to see. With DEMO_PRESETS set, that look is your preset DEMO_STYLE_PRESET (default: the second of
# DEMO_PRESET_NAMES, the one the presets scene applies); without it, a hand-set look with small
# per-photo variation. The target stays unedited and has no copies, so nothing leaks into its guess.
STYLE_TARGET=${STYLE_TARGET:-Pentax-K-1.pef}
SLIB=$WORK/style.pecat
"$PE" new "$SLIB" >/dev/null
mkdir -p "$WORK/sraw" && cp fixtures/raw/* "$WORK/sraw/"
"$PE" import "$SLIB" "$WORK/sraw" >/dev/null 2>&1
sdb=$SLIB/catalog.sqlite
STYLE_PRESET=${DEMO_STYLE_PRESET:-${DEMO_PRESET_NAMES#*,}}
pid=""
if [[ -n "${DEMO_PRESETS:-}" && -n "$STYLE_PRESET" && -f "$DEMO_PRESETS/$STYLE_PRESET.xmp" ]]; then
  "$PE" presets "$SLIB" --import "$DEMO_PRESETS/$STYLE_PRESET.xmp" >/dev/null
  pid=$("$PE" presets "$SLIB" | awk -v n="$STYLE_PRESET" 'index($0, n) { print $1; exit }')
fi
k=0
for id in $(sqlite3 "$sdb" "select i.id from images i join files f on f.id = i.file_id where f.name not like '${STYLE_TARGET%.*}.%' order by i.id"); do
  for v in 1 2; do
    vid=$("$PE" library "$SLIB" --command "{\"command\":\"createVersion\",\"imageId\":$id}" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("id") or d.get("imageId") or d["image"]["id"])')
    k=$((k + 1)); j=$(( (k * 7) % 11 - 5 ))
    if [[ -n "$pid" ]]; then
      "$PE" develop "$SLIB" "$vid" --command "{\"command\":\"applyPreset\",\"presetId\":$pid}" >/dev/null
    else
      "$PE" develop "$SLIB" "$vid" --command "{\"command\":\"set\",\"settings\":{\"contrast\":$((22 + j)),\"highlights\":$((-38 + j)),\"shadows\":$((30 - j)),\"vibrance\":$((18 + j)),\"clarity\":$((12 + j / 2)),\"blacks\":-12}}" >/dev/null
    fi
  done
done
echo "  style library: $k edited copies${pid:+ (preset: $STYLE_PRESET)}"
open -n -W --env PE_CATALOG="$SLIB" --env PE_WINDOW_SIZE=1280x800 --env PE_SNAPSHOT="$WORK/warm2.png" --env PE_SNAPSHOT_DELAY=45 "$APP"

echo "scenes:"
run library  PE_START_NAME=Leica-Q_Typ_116.dng PE_DEMO=library PE_DEMO_LIBRARY_NAME=Canon-EOS_R6.cr3 PE_SNAPSHOT_FRAMES="$PWD/$OUT/library"
run develop  PE_START_MODE=develop PE_START_NAME=Leica-Q_Typ_116.dng PE_DEMO=develop PE_SNAPSHOT_FRAMES="$PWD/$OUT/develop"
run thread   PE_START_MODE=develop PE_START_NAME=Leica-Q_Typ_116.dng PE_DEMO=thread PE_SNAPSHOT_FRAMES="$PWD/$OUT/thread" \
  PE_DEMO_TURNS="$WORK/demo-boat-1.json,$WORK/demo-boat-2.json,$WORK/demo-boat-3.json,$WORK/demo-boat-4.json" \
  PE_DEMO_PROMPTS="give it warm late-afternoon light, but keep the boat blue|a bit less warmth on the trees|now a little more contrast"
# Selection: a portrait when DEMO_EXTRA is set (the person, then their face, then a detail read clearly
# as three levels), else the canoe. The answers are saved replies (scripts/fixtures).
if [[ -n "${DEMO_EXTRA:-}" && -f "$WORK/demo-portrait-focus.json" ]]; then
  run select PE_START_MODE=develop PE_START_NAME="$PORTRAIT" PE_DEMO=select PE_SNAPSHOT_FRAMES="$PWD/$OUT/select" \
    PE_DEMO_SELECT_BOX="$PORTRAIT_BOX" PE_DEMO_SELECT_ANSWER="$WORK/demo-portrait-focus.json" PE_DEMO_PEOPLE_PARTS=1 \
    PE_DEMO_PART_ANSWER="$WORK/demo-portrait-part.json" PE_DEMO_PART_PROMPT="$PORTRAIT_PART_PROMPT"
else
  run select PE_START_MODE=develop PE_START_NAME=Leica-Q_Typ_116.dng PE_DEMO=select PE_SNAPSHOT_FRAMES="$PWD/$OUT/select" \
    PE_DEMO_SELECT_ANSWER="$WORK/demo-canoe.json" PE_DEMO_PART_ANSWER="$WORK/demo-wood.json" PE_DEMO_PART_PROMPT="warm up the wood a little"
fi
run style    PE_CATALOG="$SLIB" PE_START_MODE=develop PE_START_NAME="$STYLE_TARGET" PE_DEMO=style PE_SNAPSHOT_FRAMES="$PWD/$OUT/style"
# Presets: from a folder you name (never a path written here), e.g. DEMO_PRESETS=~/my-presets, with two of
# their names in DEMO_PRESET_NAMES ("A,B": hover A, then hover and apply B). Skipped when unset.
if [[ -n "${DEMO_PRESETS:-}" ]]; then
  mkdir -p "$WORK/presets" && cp "$DEMO_PRESETS"/*.xmp "$WORK/presets/" 2>/dev/null || true
  for f in "$WORK"/presets/*.xmp; do "$PE" presets "$LIB" --import "$f" >/dev/null; done
  run presets PE_START_MODE=develop PE_START_NAME=Leica-Q_Typ_116.dng PE_DEMO=presets PE_SNAPSHOT_FRAMES="$PWD/$OUT/presets" \
    PE_PANEL_SECTIONS=Presets PE_PANEL_SCROLL=Presets PE_PRESET_FOLDERS="${DEMO_PRESET_FOLDER:-}" PE_DEMO_PRESETS="${DEMO_PRESET_NAMES:-}"
fi
# The component gallery (PE_GALLERY=1), in three strips because a window can't be taller than the
# screen, then cut into one tile per component for the design-system beat (scripts/gallery-tiles.py).
if [[ "$WANT" == "  " || "$WANT" == *" gallery "* ]]; then
  rm -rf "${OUT:?}/gallery" && mkdir -p "$OUT/gallery"
  for variant in demo worst; do
    extra=(); [[ $variant == worst ]] && extra=(--env PE_GALLERY_WORST=1)
    for k in 0 1 2; do
      open -n -W --env PE_CATALOG="$LIB" --env PE_GALLERY=1 ${extra[@]+"${extra[@]}"} --env PE_GALLERY_SCROLL=$((k * 720)) --env PE_WINDOW_SIZE=1280x3000 \
        --env PE_SNAPSHOT="$PWD/$OUT/gallery/strip$k.png" --env PE_SNAPSHOT_DELAY=4 "$APP"
    done
    python3 scripts/gallery-tiles.py "$OUT/gallery" "$variant"
  done
fi
run settings PE_SHOW_SETTINGS=1 PE_NO_KEYCHAIN=1 PE_SNAPSHOT="$PWD/$OUT/settings/frame_000.png" PE_SNAPSHOT_DELAY=6
if [[ -n "${DEMO_EXTRA:-}" ]]; then
  run similar  PE_FIND_SIMILAR=1 PE_SNAPSHOT="$PWD/$OUT/similar/frame_000.png" PE_SNAPSHOT_DELAY=12
  run softfocus PE_DEMO=softfocus PE_SNAPSHOT_FRAMES="$PWD/$OUT/softfocus"
  run lineup   PE_START_MODE=lineup PE_LINEUP_NAMES=pexels-cottonbro-6651651.jpg,pexels-cottonbro-6651654.jpg,pexels-cottonbro-6651660.jpg,pexels-cottonbro-6651659.jpg PE_SNAPSHOT="$PWD/$OUT/lineup/frame_000.png" PE_SNAPSHOT_DELAY=10
fi
echo "frames in $OUT"
