# Fixer guide

The full reference for the Mac app and the `pe` command-line tool. For an overview, see the [README](../README.md).

## Running the app

```sh
app/build.sh                      # builds the Rust core + SwiftUI shell into app/build/PhotoEditor.app
open app/build/PhotoEditor.app    # library defaults to ~/Pictures/PhotoEditor Library.pecat
open --env PE_CATALOG=/path/Test.pecat app/build/PhotoEditor.app   # use another library
```

Fixer has two modes, switched with the control at the top of the window or the keys **G** (Library) and **D** (Develop).
The title at the top left always shows where you are: the source and photo count in Library, and the photo and its position in Develop.

## Import

**Import** (⇧⌘I) a folder, or drop one onto the empty library:
- *Add* catalogs files where they are.
- *Copy* puts them into dated folders (for example `%Y/%Y-%m-%d`).

Suspected duplicates are skipped. Imports are crash-safe and resumable. Progress and results appear as a status message at the top of the window.

## Library

- **Grid:**
  - Each cell shows the photo, a solid pick flag or a muted reject ✕, the colour label, the file name (long names are shortened in the middle so the extension stays visible) and the rating. Stars appear on unrated photos only on hover.
  - Stack, virtual-copy and missing-file badges sit inside the photo.
  - The selected photo has an amber ring, thicker on the focused one.
- **Filter bar** (above the grid): minimum rating, picked or rejected, and colour label, as direct toggles. **Clear Filters** (⌥⌘L) appears when a filter is on. If filters or a search hide every photo, the grid says so and offers Clear Filters.
- **Thumbnail size:** View › Larger / Smaller Thumbnails (⌘= / ⌘−).
- **Keys:**
  - `0`–`5` rating, `P` pick, `X` reject, `U` unflag;
  - `6`–`9` red/yellow/green/blue label;
  - arrows to move;
  - `Return`/`Space` or `D` to open in Develop.

## Develop

`Return` on a photo, or **D**, opens it with the floating inspector.

**Layout:**
- **Header:** the inspector opens with an RGB histogram from the live preview, with shadow and highlight clipping marks and the photo's ISO, focal length, aperture and shutter speed. Under it: undo and redo, a Settings menu (copy, paste and sync settings) and Reset All.
- **Sections:**
  - White balance: as shot, auto, or custom temperature and tint.
  - Tone: exposure, contrast, highlights, shadows, whites and blacks.
  - Presence: texture, clarity, dehaze, vibrance and saturation.
  - Tone curve: a point curve for RGB or for each of red, green and blue (tabs; • marks an edited channel), plus Regions sliders that lift or lower shadows, darks, lights and highlights, with movable split points. The targeted tool (T) works on the RGB curve.
  - Colour mixer: hue, saturation and luminance for eight colour bands.
  - Black & white with a per-colour mix.
  - Colour grading: shadows, midtones, highlights and overall.
  - Detail: sharpening, and luminance and colour noise reduction.
  - Effects: vignette and grain.
  - Calibration: hue and saturation of the red, green and blue primaries (each acts broadly across neighbouring colours), and a green–magenta shadow tint.
  - Geometry: perspective, and lens corrections. Automatic profiles for calibrated lenses (distortion, colour fringing and fall-off, from the Lensfun database), plus manual distortion, fringing and fall-off. DNGs get their built-in lens corrections.

  An edited section shows an amber dot and its own reset button.
- **Filmstrip:** the floating dock along the bottom. Click a photo to switch to it; arrow keys move through it.

**Sliders:**
- They update a live preview while you drag, rendered on the GPU (Metal) in about 5–15 ms. Without a GPU the CPU takes 25–55 ms.
- Grab the handle without it jumping, or click the track to jump there. Hold **Option** for fine control. Double-click resets. Arrow keys step, Shift+arrow steps by 10.
- Each release records one history step. ⌘Z/⇧⌘Z undo and redo; click any history step to return to it.

**Crop** (`R`): the inspector becomes a crop panel with aspect presets, an Angle (straighten) slider, Reset Crop and Done (`Return`). `Esc` leaves crop.

**1:1** (click the photo or press `Z`): view at full resolution there; drag to pan, click or `Esc` to go back. The 1:1 view renders only the visible part, at full resolution on the GPU (demosaic included), and matches the exported file.

**Storage:** snapshots, plus copy, paste or sync settings to selected photos (⇧⌘C / ⇧⌘V). Edits are stored in the library, never in your files; grid thumbnails update to show them.

**Missing files:** if a photo's original is missing (for example on a disconnected drive), Develop shows a saved preview and a message explaining how to reconnect it.

`Esc` returns to the grid.

### Presets

In the Presets section of the inspector:
- **Save** the photo's settings as a preset, choosing which groups to include.
- **Preview and apply:** hover a preset to preview it on the photo, and click to apply it at an **Amount** from 0 to 200 %. The applied preset turns amber with a ✓, and its values land in the sliders and curves for fine-tuning.
- **Manage** from its menu: edit (rename, folder, change groups, update from the current photo), move to a folder, duplicate, export and delete.
- **Folders:** presets can sit in folders, which open and close in the list (the folder holding the applied preset stays open). Imported Adobe-style presets keep their group as the folder, and `.pepreset` files carry theirs.
- **Import…** reads `.pepreset` files and Adobe-style `.xmp` presets. These are mapped onto Fixer's controls, so the look is similar rather than identical.
  - Carried over: tone, presence, colour mixer, black & white, colour grading, calibration, the point, region and red/green/blue curves, detail, effects, white balance and the lens-profile switch. Split toning becomes colour grading (shadow and highlight wheels).
  - A standard profile (Adobe Standard, Adobe Color and similar) counts as Fixer's own rendering. Creative profiles, defringe, automatic fringe removal and a few others have no equivalent.
  - If anything was approximated, left out or could not be read, a summary lists each preset in plain words; otherwise a short toast confirms the import.
- **Apply to many:** from the grid's right-click menu, or to every photo as it is imported (Import sheet).

On the command line: `pe presets LIB [--import FILE…] [--export ID --to FILE]`.

### Masks

In the Masks section of the inspector, which opens by itself when you select a mask:
- **Kinds:**
  - linear and radial gradients with on-photo handles (radial gradients have a rotation handle);
  - a brush (paint, `⌥` to erase);
  - luminance and colour ranges (pick colours on the photo);
  - Select Subject (Apple's on-device Vision framework);
  - Select Sky (a heuristic that works for ordinary daylight skies).
- **Combining:** add, subtract or intersect parts, and invert.
- **Adjustments per mask:** temperature, tint, exposure, contrast, highlights, shadows, whites, blacks, texture, clarity, dehaze, saturation, sharpness and noise reduction.
- **Overlay:** an amber overlay shows the selected mask on the cropped, straightened photo. Masks stay attached to the picture if you re-crop later.

## Organise

- **Collections** and collection sets: drag photos onto a collection, or right-click › Add to Collection. A collection whose name starts with an emoji uses that emoji as its icon.
- **Smart collections:** built from rules (rating, flag, label, keywords, camera, lens, exposure, dates, file type, edited, …). They always stay up to date.
- **Keywords:** hierarchical (⌘K; type `Animals > Birds` for levels).
  - The sidebar shows each keyword with the count of photos under it.
  - The keyword panel lists each keyword name first, with its parent path underneath.
- **Search and sort:** search names, keywords, cameras and lenses; filter by flag, label and rating; sort.
- **Virtual copies** (⌘'): each with its own edits.
- **Stacks:** ⌘G to group, ⇧⌘G to remove; click the badge to expand.
- **Remove from Library** (⌘⌫): never deletes files.

## Previews

- **Opening a photo:** Develop opens on a cached 2048 px preview straight away, then switches to the live render.
- **Background rendering:**
  - While you view a photo, the ones either side are rendered in the background.
  - *File › Build Previews* renders the selection (or all shown).
  - Edited grid thumbnails are re-rendered in the background too.
- **Cache:** cached previews live in `previews.sqlite` inside the library, with a 1 GB budget; the least recently used are dropped first. Deleting that file is safe.

## Export

**Export** (⇧⌘E) the selected photos:
- **Formats:** JPEG, PNG or TIFF (8 or 16-bit), or the original file.
- **Colour spaces:** sRGB, Display P3, Adobe RGB or ProPhoto, with an embedded ICC profile.
- **Size:** resize by long or short edge, width, height, fit, megapixels or percentage.
- **Sharpening:** output sharpening for screen, matte or glossy paper.
- **Metadata:** all, copyright only, or none. "All" includes keywords, with their parent levels, as standard XMP that Finder, Spotlight and other apps read.
- **File names:** built from tokens such as `{date}_{seq:3}`.

Settings can be saved as export presets. Rendering happens in the background, and when it finishes, the status message offers *Show* to reveal the files in Finder.

## Command line

```sh
cargo build --release
scripts/fetch-samples.sh              # downloads CC0 sample raws into fixtures/raw/ (about 260 MB, SHA-256 verified)
./target/release/pe info fixtures/raw/Nikon-D750.nef
./target/release/pe render fixtures/raw/Nikon-D750.nef out.tif
./target/release/pe render fixtures/raw/Nikon-D750.nef out.tif \
    --exposure 0.5 --shadows 40 --highlights -60 --contrast 20 --wb 5600,5 --curve "0,0;64,52;192,206;255,255"
./target/release/pe settings > look.json && ./target/release/pe render in.raw out.tif --settings look.json
cargo test --workspace --release      # unit tests, sample renders, golden-image regression
```

Library commands:
- **Basics:** `pe new`, `pe import [--copy-to DIR --template "%Y/%Y-%m-%d"]`, `pe ls`, `pe folders`, `pe thumb`.
- **Editing:** `pe develop LIB ID --command '{"command":"set","settings":{"exposure":0.5}}'`. Other commands include `undo`, `redo`, `reset` and `applyPreset`.
- **Organising:** `pe library LIB --command '{"command":"addKeywords","imageIds":[1],"paths":["Trips > Paris"]}'`. It also manages collections, smart collections, virtual copies and stacks.
- **Querying:** `pe ls LIB --query '{"text":"paris","collapseStacks":true}'`.
- **Exporting:** `pe export LIB [IDS…] --to DIR [--format jpeg|png|tiff|original --space srgb|p3|adobe|prophoto --long-edge 2048 --name "{date}_{seq:3}"]`, or `--settings FILE` with JSON from `pe export-settings`.

Golden images (`fixtures/golden/`) are small renders of the CC0 samples. After an intended visual change, re-baseline with
`PE_UPDATE_GOLDEN=1 cargo test --release -p pe-cli --test golden`, then review the diff.

## Developer switches

Environment variables for testing the app (pass them with `open --env NAME=value app/build/PhotoEditor.app`):

| Variable | Effect |
|---|---|
| `PE_CATALOG=<path.pecat>` | Use this library instead of the default. Use it for all testing so your own library is never touched. |
| `PE_SNAPSHOT=<out.png>` (+ `PE_SNAPSHOT_DELAY=<s>`) | Render the app's own window to a PNG after a delay (default 6 s), then quit. Needs no screen-recording permission. |
| `PE_WINDOW_SIZE=1280x800` | Size the main window at launch, for consistent snapshots. |
| `PE_START_MODE=loupe`, `PE_START_INDEX=<n>` | Start in Develop and/or on the n-th photo. |
| `PE_START_CROP`, `PE_ADD_MASK=linear\|radial\|…`, `PE_SELECT_MASK=<n>`, `PE_START_ZOOM=x,y` | Start in crop, with a new or selected mask, or at 1:1 at a point. |
| `PE_PANEL_SECTIONS=Tone,Presence`, `PE_PANEL_TAB=Geometry=Lens`, `PE_CURVE_CHANNEL=Red` | Choose which inspector sections, tabs and tone curve channel start open. |
| `PE_PRESET_FOLDERS=A,B` | Open these preset folders at launch. |
| `PE_TEST_PRESET=<id>` | Hover, click, re-hover and leave a preset as the panel does (checks that an applied preset sticks). |
| `PE_START_PRESET_IMPORT=<folder>` | Import every `.xmp`/`.pepreset` in the folder at launch (snapshots of the import summary). |
| `PE_SHOW_KEYWORDS`, `PE_START_EXPORT`, `PE_EDIT_COLLECTION=<id>` | Start with the keyword panel, the export sheet or a smart-collection editor open. |
| `PE_GALLERY=1` (+ `PE_GALLERY_WORST=1`) | Show the component gallery, with demo or worst-case data. |
| `PE_PERF_DRAG=<n>` + `PE_PERF_OUT=<file>` | Move Exposure n times at 120 Hz and write main-thread tick timings (the target median is 8.3 ms). |
| `PE_SNAPSHOT_FRAMES=<dir>` (+ `PE_SNAPSHOT_FRAME_COUNT`) | Sweep Exposure and write one window snapshot per rendered step (used for the README GIF). |
| `PE_REDUCE_TRANSPARENCY`, `PE_INCREASE_CONTRAST` | Stand in for those system accessibility settings, to check the solid-panel and strong-edge fallbacks. |

`scripts/readme-shots.sh` rebuilds a demo library from the sample raws and regenerates every image in `docs/images/`.
`scripts/check-design-tokens.sh` (run by `app/build.sh`) fails the build on raw colours or system text styles outside the
design system. See [`DESIGN.md`](../DESIGN.md).
