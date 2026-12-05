<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.png">
    <img src="docs/images/wordmark-light.png" alt="Fixtone" width="158">
  </picture>
</p>

<p align="center"><b>A darkroom for raw photos on the Mac.</b></p>

<p align="center">
  <a href="https://github.com/callumritchie/photo-editor/actions/workflows/ci.yml"><img src="https://github.com/callumritchie/photo-editor/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/licence-GPL--3.0--or--later-blue" alt="Licence: GPL-3.0-or-later">
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14+">
  <img src="https://img.shields.io/badge/core-Rust-orange" alt="Rust core">
</p>

![Fixtone's Develop view: a raw photo of a boat on a canal, with the floating inspector showing the histogram and the Tone section](docs/images/develop.png)

Fixtone is an experimental, non-destructive raw photo editor and photo library for macOS, with a Rust core and a SwiftUI shell.
Your originals stay where they are; every edit is stored as instructions in the library. It's a personal, non-commercial
project, built in the open for learning, and not affiliated with any camera or software vendor.

**Status:** milestones M0–M8 are done: the library, import, editing with live GPU sliders, history, snapshots, presets, masks,
cached previews and export. On-photo tools (M10) and assistive AI (M11) are well under way. See the [roadmap](docs/ROADMAP.md).

## Highlights

<table>
  <tr>
    <td width="50%"><img src="docs/images/library.png" alt="Library grid with ratings, pick flags, colour labels and the filter bar"><br><sub><b>Library:</b> ratings, flags, labels, stacks and a filter bar that always shows what's filtered.</sub></td>
    <td width="50%"><img src="docs/images/masks.png" alt="A linear gradient mask over the sky of a river photo, with the amber overlay"><br><sub><b>Masks:</b> gradients, brush, brightness ranges, colour picks, Subject and Sky masks.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/crop.png" alt="Crop mode on a coastal photo, with aspect ratio presets and an angle slider"><br><sub><b>Crop and straighten:</b> aspect presets and an angle slider, in their own panel.</sub></td>
    <td width="50%"><img src="docs/images/keywords.png" alt="Keywords panel and sidebar keyword tree with counts"><br><sub><b>Organise:</b> hierarchical keywords, collections, auto collections and search.</sub></td>
  </tr>
</table>

- **Live GPU rendering.** The full develop pipeline runs on Metal: 5 ms per update at defaults and about 40 ms with every local and colour control on, for a 36 MP raw on an M1 MacBook Air ([Performance](#performance)). The 1:1 view matches the exported file.
- **Every major raw format:** Bayer and X-Trans sensors, DNG (with its built-in lens corrections), and fully editable JPEGs.
- **Non-destructive edits** with per-gesture history, snapshots, presets (including `.xmp` preset import), versions, and copy, paste and sync of settings.
- **Local adjustments:** masks you can add, subtract, intersect and invert, each with its own tone, colour and detail settings.
- **Export** to JPEG, PNG or TIFF in sRGB, Display P3, Adobe RGB or ProPhoto, with resizing, output sharpening, metadata and file-name templates.
- **AI that edits with sliders, not pixels.** Describe an edit, ask about part of the photo, or ask what would improve it. Claude's answer arrives as reviewable slider changes, and on-device models handle culling, masks and matching ([AI](#ai-that-edits-with-sliders-not-pixels)).
- **Evals for the AI.** 46 cases with code-only checks, replayed for free in `cargo test`. The failures they found changed how the prompts work ([Evals](#evals)).
- **Built to judge colour:** a flat neutral surround and floating panels that never sit over the photo. One amber accent, dark only, and it respects Reduce Motion and Reduce Transparency.

<p align="center">
  <img src="docs/images/develop-drag.gif" alt="Dragging the Exposure slider: the photo and histogram update live" width="720"><br>
  <sub>Exposure updates the render and the histogram live.</sub>
</p>

## AI that edits with sliders, not pixels

![Describe an edit: Claude's suggestion shown as a before and after split, with numbered notes on the photo, follow-up chips and the cost](docs/images/assist.png)

The rule: AI in Fixtone returns slider values, masks, metadata or rankings that you can see, adjust and undo. It never
generates or replaces pixels ([why](docs/research/AI_FEATURES.md)).

| On this Mac (free) | With Claude (your own API key) |
|---|---|
| **Photo analysis** with Apple Vision: faces and eyes, focus, aesthetics, scene labels, text, horizon. It pauses while you edit. | **Describe an edit** in the AI assist tab (`⌘K`): "warmer, lift the shadows" becomes suggested values on the sliders, each with a ✓. |
| **Culling:** badges and filters for closed eyes, soft focus and the best of a burst; **Lineup** (`N`) to compare 2–8 photos; **Find Similar Shots** to stack bursts. | **Follow-ups** in a thread per photo ("a bit less", "keep the sky"), with Subtler / Stronger / Amount. **Worth trying next:** up to three numbered suggestions on the photo that the answer didn't make; **Try** sends one. |
| **Match Exposure and Colour** across a set. | **What would improve this?** Up to three observations grounded in measured clipping and brightness, each tied to its section. |
| **Masks:** Subject, Sky, Face, Eyes and Lips; **Object** (SAM 2.1 Small, click to add) and **Distance Range** (Depth Anything V2 Small), both Apache-2.0 Core ML models downloaded from Settings. | **Ask about part of the photo:** drag a box and it snaps to the object; Whole · Part · Detail (`[` `]`) narrows it to, say, the eyes or a jacket. "Make this the focus" can return a mask and a crop. |
| **Fitted presets** that find a preset's subject or sky again in each photo. **Straighten, Fix Verticals, Suggest Crop.** **Auto (my style)** learnt from your own edits. | **Auto collections described in words:** "eyes-closed rejects from Tuesday" becomes ordinary rule rows with a live count. |

**Reviewing an answer:**
- `Y` splits the photo into now and this answer, with a draggable divider. `\` shows the original.
- Numbered pins mark what's worth trying next, each linked to its row in the panel (`M` hides them).
- Thumbs up or down on replies and suggestions go in the local Assist log, for the evals.
- Nothing changes until you press **Apply**, and every answer is one undo step.

**What leaves your Mac:**
- Nothing is sent until you ask.
- A photo request sends a 1024 px preview, the slider values, your prompt and thread, and any box you drew. The coach adds measured clipping and colour statistics.
- A collection request sends no image, only your words and the names in your library (keywords, cameras, lenses, collections).
- File names and locations are never sent.

**Your key and log:**
- The key lives in the macOS Keychain.
- A request costs about $0.05 on Opus 5.5 (the default), about $0.02 on Sonnet 5.5 and under $0.01 on Haiku 5.5. These are estimates; each request shows its actual cost.
- A local Assist log (Settings › AI) records requests and outcomes for the evals. It stays on the Mac and can be turned off or cleared.

## Evals

Prompting a model to move sliders is easy to get subtly wrong, so Assist has its own evals ([`evals/`](evals/README.md)):

- **46 cases** in four suites:
  - describe: 20, including follow-ups, no-op and impossible requests;
  - selection: 10;
  - coach: 6;
  - auto collections: 10.
- The cases run on the CC0 sample raws and were built from dimension tuples, then approved by hand.
- **Pass/fail code checks** wherever something can be measured. Examples:
  - sliders moved the right way;
  - untouched sliders stayed put;
  - the explanation only mentions what changed;
  - a "centred" crop really is centred;
  - quoted clipping matches the measurement.
- **Two LLM judges, validated against my own labels.** Code can't tell whether a pin sits on the thing its note names, or whether the coach's observation is true of the photo. I labelled 199 items; each judge was tuned on part of them and measured once on items it hadn't seen:
  - pins on the named thing: TPR 93%, TNR 83%;
  - coach observations: TPR 91%, TNR 100%.

  A third judge, "does the result match the request", was retired after three tests: my own sense of "too subtle" shifted between labelling sessions, so the judge couldn't be calibrated against it, and that check stays with code. `pe eval run --judges` reports each validated judge's pass rate corrected for its own measured errors ([`evals/judges`](evals/judges/README.md)).
- **Free to replay.** Answers are cached, so `cargo test` scores them with no key or network. A prompt change marks the affected cases stale. `pe eval run --live` prints a cost estimate first and stops at `--max-spend`.
- **A review app** (`pe eval review`) shows before and after previews for every case. Notes on what looks wrong become the failure modes in [`evals/FAILURES.md`](evals/FAILURES.md).

| Run | Passed | What changed |
|---|---|---|
| 1 | 41 / 46 | First run |
| 2 | 43 / 46 | Prompt fixes for the first failure modes |
| 3 | 46 / 46 | Our own crop-helper bugs fixed |
| 4 | 37 / 46 | New checks after a review; 5 of the 9 failures were the checks' own mistakes, since fixed |
| 5 | 46 / 46 | White balance offered as Warmth |
| 6 | 45 / 46 | Section names changed; one coach answer cited trivial clipping, then passed when asked again |

Each live run costs about $0.45 on Sonnet 5.5.

What the evals caught:
- **Warmth instead of Kelvin.** Claude sometimes read the Kelvin number as the colour of the light and "cooled" an orange photo by raising it. Prompt rules didn't fix it. Offering white balance as Warmth (−100 to +100, positive is warmer) and converting back did: 16 of 16 right, against 4 of 12 wrong before.
- **Crop bugs.** Two bugs in our own crop code: side-only trims were dropped, and "square" came back tall.
- **A coach that called normal photos dark, and pins on the wrong thing.** The judges' first run found both. A prompt fix took the coach from 67% to 91% true observations (judge, corrected 73% → 100%), with no code check regressing. The pins didn't improve with a prompt rule, so they're still open, with a fix in code to come ([`evals/FAILURES.md`](evals/FAILURES.md)).
- **Edits too subtle to see.** The prompts now scale changes to the wording, and a visibility measure fitted to my own review labels flags edits nobody would notice.

The limits are written down too:
- The prompts were tuned on these same cases, so a held-out set comes next.
- Each case ran once, and only on Sonnet.
- The real Assist log hasn't been reviewed yet.

## Performance

Measured on a MacBook Air (M1, 8 GB) with other apps open. Every number, its command and its date is in [`docs/PERF.md`](docs/PERF.md).

| What | Time |
|---|---|
| GPU render per slider update, 36 MP raw at a 2048 px preview | 5 ms at defaults; 10–18 ms for clarity, texture or dehaze; about 40 ms with every local and colour control on |
| CPU reference render of the same preview | 29–31 ms at defaults |
| Full-size 36 MP render on the CPU (export path) | about 2 s |
| Main thread during a scripted Exposure drag | 14 ms median; 18–28 ms while Assist suggestions are on screen |
| 1:1 zoom on a 24 MP raw | 124 ms for the first view, 13 ms to re-render after a slider change |
| Object mask (SAM 2.1 Small on CPU and GPU) | about 5 s once per photo, then about 0.4 s per click |

What changed along the way: each row compares before and after on the same day and machine. The rows were measured
under different conditions, so they can't be compared with each other or with the table above.

| Change | Before | After | Measured |
|---|---|---|---|
| Develop pipeline moved to the GPU (9 MP preview of a 36 MP raw) | 108–201 ms on the CPU | 12–15 ms | 25 Nov, `bbc5b1b` |
| GPU pipeline warmed up when a photo opens | first render 80 ms | 16 ms | 25 Nov, `8cd13ca` |
| Histogram and colour readout moved off the main thread; inspector sections redraw only when their own values change | drag median 16.5 ms, p95 54 ms | median 8.3 ms, p95 13–15 ms | 29 Nov, `906ff10` |
| Background analysis pauses while Develop renders, not only while the mouse is down | drag median 18.1 ms | 10.6–11.2 ms | 30 Nov, `37783bc` |
| Assist views kept out of slider updates | Assist added about 1.5 ms per drag tick | 0.3–1.4 ms | 2 Dec, `67280ca` |

How it stays responsive:
- The GPU pipeline is tested against the CPU reference.
- The histogram and colour conversion run off the main thread.
- Background analysis pauses while you edit.
- Slider sections only redraw when their own values change.
- Previews are cached by settings digest (1 GB, least recently used goes first).

The scripted drag doesn't keep up with a 120 Hz display on this machine, especially with Assist suggestions showing. That's the next performance task.

## Quick start

Requires macOS 14+, Xcode command-line tools and a stable Rust toolchain (1.89+).

```sh
app/build.sh                                                     # Rust core + SwiftUI app → app/build/PhotoEditor.app
open app/build/PhotoEditor.app                                   # library: ~/Pictures/PhotoEditor Library.pecat
open --env PE_CATALOG=/tmp/Test.pecat app/build/PhotoEditor.app  # or try it on a throwaway library
```

Then **Import** (⇧⌘I) a folder of photos. For the command-line tool and sample raws:

```sh
scripts/fetch-samples.sh                                  # CC0 sample raws into fixtures/raw/ (about 260 MB)
cargo build --release
./target/release/pe render fixtures/raw/Nikon-D750.nef out.tif --exposure 0.5 --highlights -60
cargo test --workspace --release                          # unit tests, sample renders, golden images
```

The [guide](docs/GUIDE.md) covers every feature, the full `pe` command line and the developer switches.

## Keyboard

**Library**

| Keys | Action | Keys | Action |
|---|---|---|---|
| `G` / `D` | Library / Develop | `N` | Lineup (compare 2–8 photos) |
| `0`–`5` | Rating | `⌘'` | New version |
| `P` / `X` / `U` | Pick / reject / unflag | `⌘G` / `⇧⌘G` | Stack / unstack |
| `6`–`9` | Red / yellow / green / blue label | `⌘K` | Keywords |
| Arrows | Move through photos | `⇧⌘C` / `⇧⌘V` | Copy / paste settings |
| `Return` or `Space` | Open in Develop | `⇧⌘I` / `⇧⌘E` | Import / export |
| `⌘=` / `⌘−` | Thumbnail size | `⌥⌘L` | Clear filters |

**Develop**

| Keys | Action | Keys | Action |
|---|---|---|---|
| `⌘K` | Describe an edit | `\` | Show the original |
| `Return` | Send, or apply when the field is empty | `Y` | Before and after split |
| `Esc` | Discard, then back (crop, zoom, Develop) | `M` | Show or hide the numbered pins |
| `R` | Crop | `[` / `]` | Narrow / widen a selection |
| `Z` | 1:1 zoom | `W` | White-balance picker |
| `⌘Z` / `⇧⌘Z` | Undo / redo | `T` / `J` | Targeted adjustment / clipping |

## How it works

```mermaid
flowchart LR
  app["SwiftUI app<br/>(app/)"] -->|C ABI| ffi["pe-ffi"]
  cli["pe CLI"] --> catalog
  ffi --> catalog["pe-catalog<br/>library, import, history"]
  ffi --> develop["pe-develop<br/>edit model"]
  ffi --> gpu["pe-gpu<br/>Metal render"]
  ffi --> export["pe-export"]
  ffi --> assist["pe-assist<br/>Claude, slider proposals"]
  evals["pe-evals"] --> assist
  catalog --> preview["pe-preview"]
  gpu --> pipeline["pe-pipeline<br/>CPU reference"]
  export --> pipeline
  pipeline --> raw["pe-raw<br/>decode"]
  pipeline --> colour["pe-colour"]
  pipeline --> lens["pe-lens<br/>Lensfun profiles"]
```

The develop pipeline, from sensor data to the screen:

```mermaid
flowchart TB
  subgraph decode [Decode]
    direction LR
    A[Raw decode] --> B[Black and white levels] --> C[Demosaic] --> D[White balance and<br/>highlight recovery]
  end
  subgraph tone [Scene-linear Rec.2020]
    direction LR
    E[Exposure] --> F[Local shadows<br/>and highlights] --> G[Contrast]
  end
  subgraph output [Display]
    direction LR
    H[Filmic display transform] --> I[Gamut-mapped output] --> J[Curve] --> K[Orientation]
  end
  decode --> tone --> output
```

See [`docs/PIPELINE.md`](docs/PIPELINE.md) for how each stage works.

| Crate | Purpose |
|---|---|
| `crates/raw` (`pe-raw`) | Raw decoding into a decoder-independent `RawFrame` |
| `crates/colour` (`pe-colour`) | Matrix maths, primaries, transfer functions, output colour spaces, ICC profile writer |
| `crates/pipeline` (`pe-pipeline`) | CPU reference render pipeline |
| `crates/gpu` (`pe-gpu`) | GPU (wgpu/Metal) version of the develop pipeline, tested against the CPU reference |
| `crates/develop` (`pe-develop`) | Editing model: slider schema, groups, settings digest, history labels |
| `crates/catalog` (`pe-catalog`) | Photo library: SQLite catalog, import, queries, ratings/flags/labels, develop history/snapshots/presets |
| `crates/lens` (`pe-lens`) | Lens profile lookup from the Lensfun database (CC BY-SA 3.0 data, shipped separately) |
| `crates/preview` (`pe-preview`) | Thumbnails and full-size previews, and the stores that cache them |
| `crates/export` (`pe-export`) | Export: resizing, output sharpening, JPEG/PNG/TIFF writers with ICC profiles and EXIF, file naming |
| `crates/assist` (`pe-assist`) | Assist: asks Claude for edits and checks the answer into a slider proposal (never pixels) |
| `crates/evals` (`pe-evals`) | Evals for Assist: cases, code checks, cached replay, visibility measure |
| `crates/ffi` (`pe-ffi`) | C interface used by the Mac app |
| `crates/cli` (`pe`) | Development command-line tool |
| `app/` | SwiftUI Mac app (Swift package, `DesignSystem/` module, `build.sh`), including on-device AI with Vision and Core ML |

## Design

The interface follows a small design system: tokens and components in `app/Sources/PhotoEditor/DesignSystem/`,
mirrored in [`docs/design/tokens.json`](docs/design/tokens.json). [`DESIGN.md`](DESIGN.md) holds the rules, and a build check
keeps raw colours out of view code. The redesign started from an audit of the original interface
([`docs/design/AUDIT.md`](docs/design/AUDIT.md)):

| Before | After |
|---|---|
| ![The original Develop view: light grey system chrome](docs/design/baseline/03-single-develop.png) | ![The redesigned Develop view](docs/images/develop.png) |

## Principles

- **AI suggests; you decide.** AI output is always something you can inspect and undo: slider values, masks, flags or
  groups. Nothing is applied until you press Apply, and cloud requests only happen when you ask, with your own key.
- **Independent implementation.** All code here is original or comes from openly licensed libraries. No proprietary code, assets,
  presets, profiles or tuning data are used.
- **Interoperability from permitted sources only.** Compatibility with other applications' files (for example importing XMP
  develop presets) is built only from public specifications, observation of the user's own data files, and open
  literature. Every such fact is recorded with its source in [`INTEROP.md`](INTEROP.md).
- **Test data is public domain.** Sample raws come from [raw.pixls.us](https://raw.pixls.us/) and are limited to files dedicated
  under CC0. They are downloaded on demand and never committed. The screenshots above use those samples.

## Licence

GPL-3.0-or-later. See [`LICENSE`](LICENSE) and third-party notices in [`THIRD_PARTY.md`](THIRD_PARTY.md).

DNG and Adobe RGB are trademarks of Adobe Inc., used only to name the file format and colour space. Other camera and software
names are trademarks of their respective owners and are used only to describe compatibility.
