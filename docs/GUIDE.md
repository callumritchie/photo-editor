# Fixtone guide

The full reference for the Mac app and the `pe` command-line tool. For an overview, see the [README](../README.md).

## Running the app

```sh
app/build.sh                      # builds the Rust core + SwiftUI shell into app/build/PhotoEditor.app
open app/build/PhotoEditor.app    # library defaults to ~/Pictures/PhotoEditor Library.pecat
open --env PE_CATALOG=/path/Test.pecat app/build/PhotoEditor.app   # use another library
```

Fixtone has two modes, switched with the control at the top of the window or the keys **G** (Library) and **D** (Develop).
The title at the top left always shows where you are: the source and photo count in Library, and the photo and its position in Develop.

## Import

**Import** (⇧⌘I) a folder, or drop one onto the empty library:
- *Add* catalogs files where they are.
- *Copy* puts them into dated folders (for example `%Y/%Y-%m-%d`).

Suspected duplicates are skipped. Imports are crash-safe and resumable. Progress and results appear as a status message at the top of the window.

## Library

- **Grid:**
  - Each cell shows the photo, a solid pick flag or a muted reject ✕, the colour label, the file name (long names are shortened in the middle so the extension stays visible) and the rating. Stars appear on unrated photos only on hover.
  - Stack, version and missing-file badges sit inside the photo.
  - The selected photo has an amber ring, thicker on the focused one.
- **Filter bar** (above the grid): minimum rating, picked or rejected, and colour label, as direct toggles. **Clear Filters** (⌥⌘L) appears when a filter is on. If filters or a search hide every photo, the grid says so and offers Clear Filters.
- **Culling help** (from background analysis; see [Assist](#assist-ai)): at most two badges per photo (best of a group of similar shots, eyes closed, soft focus), and Culling filters in the filter bar: Eyes closed, Soft focus, Best picks, Not analysed. Nothing is flagged or rejected for you.
- **Lineup** (`N`, or Photo › Lineup): 2–8 selected photos side by side at the largest size that fits. `P`/`X`/`U` flag the focused photo (`X` also takes it out of the lineup), `0`–`5` rate, ←/→ move, `⌫` removes, `F` shows face boxes (amber where eyes are closed), `Esc` or `G` goes back.
- **Find Similar Shots** (Photo menu): groups bursts and near-duplicates in the selection (or everything shown) and offers to stack each group with its best pick on top. The best pick weighs sharpness, open eyes and the aesthetic score; your own pick flag and rating always win.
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
  - Definition & Color: texture, clarity, dehaze, vibrance and saturation.
  - Tone curve: a point curve for RGB or for each of red, green and blue (tabs; • marks an edited channel), plus Regions sliders that lift or lower shadows, darks, lights and highlights, with movable split points. The targeted tool (T) works on the RGB curve.
  - Colour mixer: hue, saturation and luminance for eight colour bands.
  - Black & white with a per-colour mix.
  - Colour grading: shadows, midtones, highlights and overall.
  - Detail: sharpening, and luminance and colour noise reduction.
  - Effects: vignette and grain.
  - Calibration: hue and saturation of the red, green and blue primaries (each acts broadly across neighbouring colours), and a green–magenta shadow tint.
  - Geometry: perspective, and lens corrections. Automatic profiles for calibrated lenses (distortion, colour fringing and fall-off, from the Lensfun database), plus manual distortion, fringing and fall-off. DNGs get their built-in lens corrections.

  An edited section shows an amber dot and its own reset button.

**Compare:** the Original · Split control under the photo.
- **Original** (`\`) shows the photo with no edits at all, uncropped, labelled "Original, unedited". Any edit switches it off.
- **Split** (`Y`) puts the original on the left of a divider and your edit on the right, with the same crop so the halves line up. Drag the line or its handle; the arrow keys move it in VoiceOver. While Assist suggestions are showing, Split turns on by itself and compares the photo now with the suggestion; Apply or Discard puts it back how it was. Split is off at 1:1.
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
- **Folders:** presets can sit in folders, which open and close in the list (the folder holding the applied preset stays open). Imported XMP presets keep their group as the folder, and `.pepreset` files carry theirs.
- **Import…** reads `.pepreset` files and `.xmp` develop presets from other raw editors. These are mapped onto Fixtone's controls, so the look is similar rather than identical.
  - Carried over: tone, definition, colour mixer, black & white, colour grading, calibration, the point, region and red/green/blue curves, detail, effects, white balance and the lens-profile switch. Split toning becomes colour grading (shadow and highlight wheels).
  - A standard camera profile counts as Fixtone's own rendering. Creative profiles, defringe, automatic fringe removal and a few others have no equivalent.
  - If anything was approximated, left out or could not be read, a summary lists each preset in plain words; otherwise a short toast confirms the import.
- **Apply to many:** from the grid's right-click menu, or to every photo as it is imported (Import sheet).

On the command line: `pe presets LIB [--import FILE…] [--export ID --to FILE]`.

### Masks

In the Masks section of the inspector, which opens by itself when you select a mask:
- **Kinds:**
  - linear and radial gradients with on-photo handles (radial gradients have a rotation handle);
  - a brush (paint, `⌥` to erase);
  - brightness ranges and colour picks (pick colours on the photo);
  - Subject (Apple's on-device Vision framework);
  - Sky (a heuristic that works for ordinary daylight skies);
  - Object: click the photo to add to the object, ⌥-click to remove (needs the click-to-mask model, see Settings › AI);
  - Distance Range: a band from far to near (needs the depth model);
  - Face, Eyes and Lips of everyone in the photo (Vision face landmarks).
- **Combining:** add, subtract or intersect parts, and invert.
- **Adjustments per mask:** temperature, tint, exposure, contrast, highlights, shadows, whites, blacks, texture, clarity, dehaze, saturation, sharpness and noise reduction.
- **Fitted presets:** when a preset, paste or sync brings Subject, Sky, Face, Eyes, Lips or Depth masks from another photo, they are found again in this photo ("Refit Masks" in the history). Presets that carry such masks show a wand. Object mask masks can't adapt (they need your clicks).
- **Overlay:** an amber overlay shows the selected mask on the cropped, straightened photo. Masks stay attached to the picture if you re-crop later.

## Organise

- **Collections** and collection groups: drag photos onto a collection, or right-click › Add to Collection. A collection whose name starts with an emoji uses that emoji as its icon.
- **Auto collections:** built from rules (rating, flag, label, keywords, camera, lens, exposure, dates, file type, edited, and the analysis fields: faces, eyes closed, soft focus, best pick, aesthetic score, subject, text in the photo). They always stay up to date. In a new auto collection you can also *Describe the photos…* in words; Claude writes ordinary rule rows (using your library's own keywords, cameras and collections), shows how many photos match, and you check them before saving.
- **Keywords:** hierarchical (⌘K; type `Animals > Birds` for levels).
  - The sidebar shows each keyword with the count of photos under it.
  - The keyword panel lists each keyword name first, with its parent path underneath.
- **Search and sort:** search names, keywords, cameras and lenses; filter by flag, label and rating; sort.
- **Versions** (⌘'): each with its own edits.
- **Stacks:** ⌘G to group, ⇧⌘G to remove; click the badge to expand.
- **Remove from Library** (⌘⌫): never deletes files.

## Assist (AI)

AI in Fixtone suggests; you decide. Its output is always slider values, masks, flags or groups you can see and undo, never new pixels.

- **On this Mac (free):** background photo analysis (Apple Vision: faces and eyes, focus, aesthetic score, scene labels, text in the photo, horizon, a similarity fingerprint), culling help, Lineup, similar shots, Match, masks, Straighten, Fix Verticals, crop suggestions and Auto (my style). Analysis pauses while you edit; the toolbar pill shows its progress (click it to pause). Turn it off or redo it in Settings › AI.
- **With Claude (your own API key, pay as you go):** Describe an edit, the edit coach, and auto collections described in words. Add the key in **Settings › AI** (⌘,); it's kept in your Keychain. Each request shows its cost (estimates: about $0.05 on Opus 5.5, the default; about $0.02 on Sonnet 5.5; under $0.01 on Haiku 5.5), and the month's spend is shown in Settings. Nothing is sent until you ask. A photo request sends a 1024 px preview, the slider table with its current values, your prompt and the thread so far, and any box you drew; the coach adds measured clipping and colour statistics. A collection request sends no image, only your description, today's date and the names in your library (keywords, cameras, lenses, collections, scene labels). File names, locations and the rest of the library are never sent.

In Develop:
- **AI assist tab:** the inspector has two tabs, **Adjust** (the sliders) and **AI assist** (⌘K opens it with the cursor in the field). Describe what you want ("warmer, lift the shadows"): your request shows as a bubble, Claude's reply under it, and the suggestions land on the sliders in Adjust as amber ghost thumbs with a ✓ each; the photo previews the accepted ones. **N changes** lists them in place, by section, from → to, each with its tick. **Apply** (↩ with the field empty) makes one history step; **Discard** (Esc) leaves everything as it was. Thumbs up or down on a reply (and on a suggestion) go in the Assist log for the evals.
- **Follow-ups:** each photo keeps a thread of what you asked. Type a follow-up ("a bit less", "keep the floor neutral") and Claude refines the same suggestion, knowing what came before; the photo is sent once, so follow-ups cost less. Before the first request, chips offer starting points from the photo (clipped highlights, a dark exposure, faces). **Subtler** and **Stronger** (and the **Amount** slider, 0–150%) scale the suggestion on this Mac without a request. ↩ sends what you typed; with the field empty, ↩ applies. Follow-ups build on the draft: nothing is applied until you press Apply, and the card says "Not applied yet · 2 requests". The thread stays after Apply; Discard or **New thread** starts again.
- **Worth trying next:** under the conversation, up to three further improvements Claude spotted that this answer does not make, each a numbered pin on the photo. They are not in the preview. **Try** (on the row, or in the pin's note) sends one as your next request, building on the draft. Hover a pin and its row lights up (and the other way round); click either for the note. A thumbs-down hides a suggestion (Undo brings it back) and offers optional reasons. For the coach, the same list shows what it noticed, already in its suggestions, with **Show clipping** where that's the point. **Show on photo** (or **M**) hides the pins; they also hide while you move the compare divider and on the original.
- **Ask about part of the photo:** drag a box on the photo. With the click-to-mask model downloaded it snaps to the object inside (⌥-drag keeps the box as drawn). A popover beside it offers "Ask about this…" and chips (Make this the focus, Centre the crop on this, Brighten this). **Whole · Part · Detail** (or `[` and `]`) picks how much of the object; click inside the selection to narrow to the part under the pointer, ⇧-click to add, ⌥-click to subtract; with faces in the photo, **Face**, **Eyes** and **Lips** select those. Claude can then suggest a new mask on the selection, a mask on everything around it, and a crop, listed under **Also changes** with their own ticks (the crop shows as a dashed outline). Apply makes them one history step; the masks are named "Assist: …" and stay editable in Masks. Esc closes the popover, then clears the selection. A click without a drag still zooms to 1:1.
- **Assist log:** Fixtone keeps a log of your Assist requests on this Mac (`~/Library/Application Support/Fixtone/assist-traces.jsonl`): what you asked, Claude's answer, cost and time, and whether you applied, discarded or followed it up. It holds no images, no key and no folder names, and is used for evals (`evals/README.md`). Settings › AI › Assist log turns it off, shows it in Finder and clears it.
- **Evals:** `pe eval run` checks Assist's answers against hand-written cases (free replay of cached answers; `--live` asks Claude, capped at `--max-spend`), `pe eval traces` summarises your Assist log, and `pe eval style CATALOG` scores Auto (my style) on a copy. See `evals/README.md`.
- **What would improve this?**: up to three observations, each shown under the section it affects (the eye button shows clipping on the photo), with suggested values on the sliders.
- **Auto (my style)**: suggestions learnt from photos you've edited (on this Mac; needs at least 20), with how many similar photos it's based on and how confident it is.
- **Match Exposure and Colour** (Photo menu, two or more selected): makes the others look like a reference, over faces or the whole photo. Only Exposure and White Balance change; photos of different scenes are flagged and left unticked.
- **Crop tool:** **Straighten** (verticals upright, or the horizon level when there are no verticals), **Fix Verticals** (also corrects converging verticals) and **Suggest Crop** (click again for the next).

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
- **Organising:** `pe library LIB --command '{"command":"addKeywords","imageIds":[1],"paths":["Trips > Paris"]}'`. It also manages collections, auto collections, versions and stacks.
- **Querying:** `pe ls LIB --query '{"text":"paris","collapseStacks":true}'`.
- **Analysis and AI:** `pe analysis LIB --command '{"command":"similarGroups"}'` (also `progress`, `pending`, `match`, `perspective`, `suggestCrops`, `predictStyle`, `reset`); with `ANTHROPIC_API_KEY` set, `pe assist LIB ID --prompt "warmer"` (or `--coach`; `--apply` commits) and `pe describe-collection LIB "closed eyes from Tuesday"`.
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
| `PE_START_MODE=develop`, `PE_START_INDEX=<n>`, `PE_START_NAME=<file>` | Start in Develop and/or on the n-th photo, or on that file's original. |
| `PE_NO_KEYCHAIN=1` | Never read the saved Claude key from the Keychain (demo captures). |
| `PE_START_CROP`, `PE_ADD_MASK=linear\|radial\|…`, `PE_SELECT_MASK=<n>`, `PE_START_ZOOM=x,y` | Start in crop, with a new or selected mask, or at 1:1 at a point. |
| `PE_PANEL_SECTIONS="Tone,Definition & Color"`, `PE_PANEL_TAB=Geometry=Lens`, `PE_CURVE_CHANNEL=Red` | Choose which inspector sections, tabs and tone curve channel start open. |
| `PE_PRESET_FOLDERS=A,B` | Open these preset folders at launch. |
| `PE_TEST_PRESET=<id>` | Hover, click, re-hover and leave a preset as the panel does (checks that an applied preset sticks). |
| `PE_START_PRESET_IMPORT=<folder>` | Import every `.xmp`/`.pepreset` in the folder at launch (snapshots of the import summary). |
| `PE_SHOW_KEYWORDS`, `PE_START_EXPORT`, `PE_EDIT_COLLECTION=<id>` | Start with the keyword panel, the export sheet or an auto-collection editor open. |
| `PE_GALLERY=1` (+ `PE_GALLERY_WORST=1`) | Show the component gallery, with demo or worst-case data. |
| `PE_PERF_DRAG=<n>` + `PE_PERF_OUT=<file>` | Move Exposure n times at 120 Hz and write main-thread tick timings (the target median is 8.3 ms). |
| `PE_SNAPSHOT_FRAMES=<dir>` (+ `PE_SNAPSHOT_FRAME_COUNT`) | Sweep Exposure and write one window snapshot per rendered step (used for the README GIF). |
| `PE_NO_ANALYSIS`, `PE_PERF_ANALYSIS` | Don't start background analysis; or keep analysing during a scripted drag (worst-case performance). |
| `PE_START_MODE=lineup` (+ `PE_LINEUP_COUNT` or `PE_LINEUP_NAMES=a,b,…`), `PE_AI_FILTER=eyesClosed\|…`, `PE_FIND_SIMILAR` | Start in Lineup, with a culling filter, or with Find Similar Shots open. |
| `PE_ASSIST_FIXTURE=<json>` (+ `PE_START_ASSIST`, `PE_ASSIST_APPLY`) | Show a saved Claude answer (`crates/assist/tests/fixtures/`), without a request, and optionally apply it. |
| `PE_COMPARE=original\|split` (+ `PE_SPLIT_X=0.3`) | Open Develop with Original or Split on, and the divider at that fraction. |
| `PE_ASSIST_FIXTURE2=<json>` + `PE_ASSIST_FOLLOWUP=<text>` (+ `PE_ASSIST_AMOUNT=0.5`) | After `PE_ASSIST_FIXTURE`, answer a follow-up from a second saved answer, and set Amount. |
| `PE_MARKER_OPEN=n` | With `PE_ASSIST_FIXTURE`, open marker n's note. |
| `PE_ASSIST_SELECT=l,t,r,b` (+ `PE_ASSIST_SELECT_PLAIN=1`) | Start with that part of the photo selected (fractions of the shown photo), snapped to the object unless plain. |
| `PE_ASSIST_TURNS=n` | With `PE_ASSIST_FIXTURE`, start with n earlier requests in the thread (worst-case checks; fixtures `worst-r6.json`, `worst-focus-r6.json`). |
| `PE_PERF_OFF=thread,refine,chips,also,markers,selection,split,compare` | Leave those Assist pieces out, to bisect slider-drag cost with `PE_PERF_DRAG`. |
| `PE_TRACE_LOG=<file>` | Write the Assist log there instead of App Support (and log saved answers too), so test runs stay out of your real log. |
| `PE_START_STYLE`, `PE_SHOW_SETTINGS`, `PE_NEW_AUTO_COLLECTION`, `PE_SHOW_MATCH=<n>` | Run Auto (my style), or open Settings › AI, a new auto collection or Match for the first n photos. |
| `PE_DEMO=develop\|thread\|select\|style\|presets` + `PE_SNAPSHOT_FRAMES=<dir>` (`PE_DEMO_TURNS`, `PE_DEMO_PROMPTS`, `PE_DEMO_SELECT_ANSWER`, `PE_DEMO_PRESETS`), `PE_PANEL_SCROLL=<section>` | Play a demo-reel scene and save each step with a timeline of control positions (`scripts/capture-demo.sh`, `demo/`); scroll the inspector to a section. |
| `PE_DOWNLOAD_MODELS`, `PE_OBJECT_POINTS=x,y;…` | Download the on-device models; simulate clicks for an Object mask. |
| `PE_REDUCE_TRANSPARENCY`, `PE_INCREASE_CONTRAST` | Stand in for those system accessibility settings, to check the solid-panel and strong-edge fallbacks. |

`scripts/readme-shots.sh` rebuilds a demo library from the sample raws and regenerates every image in `docs/images/`.
`scripts/check-design-tokens.sh` (run by `app/build.sh`) fails the build on raw colours or system text styles outside the
design system. See [`DESIGN.md`](../DESIGN.md).
