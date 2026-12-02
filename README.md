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

**Status:** milestones M0–M8 are done. That covers the library, import, editing with live GPU sliders, history, snapshots, presets, masks, cached previews and export. See the [roadmap](docs/ROADMAP.md).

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

- **Live GPU rendering.** Sliders update the full develop pipeline on Metal in about 5–15 ms, and the 1:1 view matches the exported file.
- **Every major raw format:** Bayer and X-Trans sensors, DNG (with its built-in lens corrections), and fully editable JPEGs.
- **Non-destructive edits** with per-gesture history, snapshots, presets (including `.xmp` preset import), versions, and copy, paste and sync of settings.
- **Local adjustments:** masks you can add, subtract, intersect and invert, each with its own tone, colour and detail settings.
- **Export** to JPEG, PNG or TIFF in sRGB, Display P3, Adobe RGB or ProPhoto, with resizing, output sharpening, metadata and file-name templates.
- **Built to judge colour:** a flat neutral surround and floating panels that never sit over the photo. One amber accent, dark only, and it respects Reduce Motion and Reduce Transparency.

<p align="center">
  <img src="docs/images/develop-drag.gif" alt="Dragging the Exposure slider: the photo and histogram update live" width="720"><br>
  <sub>Exposure updates the render and the histogram live. The main thread keeps a median 8.3 ms per update during a 120 Hz drag.</sub>
</p>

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

| Keys | Action | Keys | Action |
|---|---|---|---|
| `G` / `D` | Library / Develop | `R` | Crop |
| `0`–`5` | Rating | `Z` | 1:1 zoom |
| `P` / `X` / `U` | Pick / reject / unflag | `⌘Z` / `⇧⌘Z` | Undo / redo |
| `6`–`9` | Red / yellow / green / blue label | `⌘K` | Keywords |
| Arrows | Move through photos | `⇧⌘I` / `⇧⌘E` | Import / export |
| `Return` | Open in Develop, or apply crop | `⌘=` / `⌘−` | Thumbnail size |
| `Esc` | Back (leaves crop, zoom or Develop) | `⌥⌘L` | Clear filters |

## How it works

```mermaid
flowchart LR
  app["SwiftUI app<br/>(app/)"] -->|C ABI| ffi["pe-ffi"]
  cli["pe CLI"] --> catalog
  ffi --> catalog["pe-catalog<br/>library, import, history"]
  ffi --> develop["pe-develop<br/>edit model"]
  ffi --> gpu["pe-gpu<br/>Metal render"]
  ffi --> export["pe-export"]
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
| `crates/ffi` (`pe-ffi`) | C interface used by the Mac app |
| `crates/cli` (`pe`) | Development command-line tool |
| `app/` | SwiftUI Mac app (Swift package, `DesignSystem/` module, `build.sh`) |

## Design

The interface follows a small design system: tokens and components in `app/Sources/PhotoEditor/DesignSystem/`,
mirrored in [`docs/design/tokens.json`](docs/design/tokens.json). [`DESIGN.md`](DESIGN.md) holds the rules, and a build check
keeps raw colours out of view code. The redesign started from an audit of the original interface
([`docs/design/AUDIT.md`](docs/design/AUDIT.md)):

| Before | After |
|---|---|
| ![The original Develop view: light grey system chrome](docs/design/baseline/03-single-develop.png) | ![The redesigned Develop view](docs/images/develop.png) |

## Principles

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
