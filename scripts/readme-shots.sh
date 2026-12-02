#!/usr/bin/env bash
# Regenerate the README images in docs/images/ from the CC0 sample raws (run scripts/fetch-samples.sh first).
# Builds a throwaway demo library, sets realistic ratings, labels, keywords, collections and edits, then
# uses the app's dev snapshot hooks. Never touches your own library.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"

OUT=docs/images
APP=app/build/PhotoEditor.app
PE=target/release/pe
WORK=$(mktemp -d)
LIB=$WORK/readme.pecat
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

cargo build --release -q -p pe-cli 2>/dev/null
app/build.sh >/dev/null 2>&1

# --- demo library -----------------------------------------------------------------------------------
"$PE" new "$LIB" >/dev/null
"$PE" import "$LIB" fixtures/raw >/dev/null 2>&1
db=$LIB/catalog.sqlite
id_of() { sqlite3 "$db" "select i.id from images i join files f on f.id = i.file_id where f.name = '$1' and i.master_id is null"; }
# Grid position of a file under the default sort (capture time, ascending, stacks collapsed to their top photo).
index_of() {
  sqlite3 "$db" "select f.name from images i join files f on f.id = i.file_id
                 where i.master_id is null and (i.stack_id is null or i.stack_position = 0) order by i.capture_time" \
    | grep -n -x "$1" | cut -d: -f1 | awk '{ print $1 - 1 }'
}

sqlite3 "$db" <<'SQL'
UPDATE images SET rating = 5, flag = 1, label = 'green' WHERE file_id = (SELECT id FROM files WHERE name = 'Leica-Q_Typ_116.dng');
UPDATE images SET rating = 4, flag = 1 WHERE file_id = (SELECT id FROM files WHERE name = 'Pentax-K-1.pef');
UPDATE images SET rating = 4, label = 'blue' WHERE file_id = (SELECT id FROM files WHERE name = 'Ricoh-GR_III.dng');
UPDATE images SET rating = 3 WHERE file_id = (SELECT id FROM files WHERE name = 'Fujifilm-X-Pro2-uncompressed.raf');
UPDATE images SET rating = 3, label = 'red' WHERE file_id = (SELECT id FROM files WHERE name = 'Nikon-D750.nef');
UPDATE images SET rating = 2, label = 'yellow' WHERE file_id = (SELECT id FROM files WHERE name = 'Fujifilm-X-T3.raf');
UPDATE images SET flag = -1 WHERE file_id = (SELECT id FROM files WHERE name = 'Panasonic-DC-G9.rw2');
SQL

lib() { "$PE" library "$LIB" --command "$1" >/dev/null; }
LEICA=$(id_of Leica-Q_Typ_116.dng); PEF=$(id_of Pentax-K-1.pef); PDNG=$(id_of Pentax-K-1.dng)
RICOH=$(id_of Ricoh-GR_III.dng); XT4=$(id_of Fujifilm-X-T4-lossless.raf); OLY=$(id_of Olympus-E-M1MarkII.orf)
lib "{\"command\":\"addKeywords\",\"imageIds\":[$PEF,$PDNG],\"paths\":[\"Landscape > River\",\"Mountains\"]}"
lib "{\"command\":\"addKeywords\",\"imageIds\":[$LEICA],\"paths\":[\"Landscape > Wetland\",\"Boats\"]}"
lib "{\"command\":\"addKeywords\",\"imageIds\":[$RICOH],\"paths\":[\"Landscape > Coast\"]}"
lib "{\"command\":\"addKeywords\",\"imageIds\":[$XT4,$OLY],\"paths\":[\"Reference > Colour chart\"]}"
lib '{"command":"createCollection","name":"Trips","kind":"set"}'
TRIPS=$(sqlite3 "$db" "select id from collections where name = 'Trips'")
lib "{\"command\":\"createCollection\",\"name\":\"Alps\",\"kind\":\"collection\",\"parentId\":$TRIPS}"
lib '{"command":"createCollection","name":"Portfolio","kind":"collection"}'
ALPS=$(sqlite3 "$db" "select id from collections where name = 'Alps'")
PORT=$(sqlite3 "$db" "select id from collections where name = 'Portfolio'")
lib "{\"command\":\"addToCollection\",\"id\":$ALPS,\"imageIds\":[$PEF,$PDNG]}"
lib "{\"command\":\"addToCollection\",\"id\":$PORT,\"imageIds\":[$LEICA,$RICOH,$PEF]}"
lib "{\"command\":\"stack\",\"imageIds\":[$PEF,$PDNG]}"

# A gentle edit on the hero photo, so the inspector shows edited sections.
"$PE" develop "$LIB" "$LEICA" --command '{"command":"set","settings":{"exposure":0.25,"contrast":12,"highlights":-38,"shadows":22,"vibrance":14}}' >/dev/null

# --- captures ---------------------------------------------------------------------------------------
shot() { # name, then env pairs
  local name=$1; shift
  local args=()
  for e in PE_CATALOG="$LIB" PE_WINDOW_SIZE=1280x800 PE_SNAPSHOT="$WORK/$name.png" "$@"; do args+=(--env "$e"); done
  open -n -W "${args[@]}" "$APP"
  sips -Z 1600 "$WORK/$name.png" --out "$OUT/$name.png" >/dev/null
  echo "  $OUT/$name.png"
}
HERO=$(index_of Leica-Q_Typ_116.dng); RIVER=$(index_of Pentax-K-1.pef); COAST=$(index_of Ricoh-GR_III.dng)
echo "screens:"
shot develop  PE_START_MODE=develop PE_START_INDEX="$HERO" PE_PANEL_SECTIONS="Tone,Definition & Color" PE_SNAPSHOT_DELAY=25
shot library  PE_START_INDEX="$HERO" PE_SNAPSHOT_DELAY=8
shot masks    PE_START_MODE=develop PE_START_INDEX="$RIVER" PE_ADD_MASK=linear PE_SNAPSHOT_DELAY=20
shot crop     PE_START_MODE=develop PE_START_INDEX="$COAST" PE_START_CROP=1 PE_SNAPSHOT_DELAY=20
shot keywords PE_SHOW_KEYWORDS=1 PE_START_INDEX="$RIVER" PE_SNAPSHOT_DELAY=8
# A real Sonnet 5.5 answer for this photo, saved once (no request is made here).
shot assist   PE_START_MODE=develop PE_START_INDEX="$RIVER" PE_ASSIST_FIXTURE="$PWD/scripts/fixtures/assist-river.json" \
  PE_START_ASSIST="brighter and more vivid, bring out the clouds" PE_SPLIT_X=0.45 PE_SNAPSHOT_DELAY=14

echo "gif:"
open -n -W --env PE_CATALOG="$LIB" --env PE_WINDOW_SIZE=1280x800 --env PE_START_MODE=develop --env PE_START_INDEX="$HERO" \
  --env PE_PANEL_SECTIONS=Tone --env PE_SNAPSHOT_FRAMES="$WORK/frames" --env PE_SNAPSHOT_FRAME_COUNT=24 "$APP"
swift scripts/make-gif.swift "$OUT/develop-drag.gif" 900 0.09 "$WORK"/frames/frame_*.png

echo "wordmarks:"
swift scripts/render-icon.swift docs/design/brand/fixtone-wordmark-on-dark.svg "$OUT/wordmark-dark.png" 474 192 >/dev/null
swift scripts/render-icon.swift docs/design/brand/fixtone-wordmark-on-light.svg "$OUT/wordmark-light.png" 474 192 >/dev/null
echo "  $OUT/wordmark-dark.png, $OUT/wordmark-light.png"
