# AI-native and AI-enhanced features: research and shortlist

Status: research, November 2026. No code yet. Each shortlisted feature gets its own plan before it is built.

## The boundary: an editor, not a pixel generator

Fixtone is a non-destructive raw developer and library. AI features must stay inside that model.

- **In scope:** the AI outputs **parameters, masks, metadata or rankings**. The user sees them as slider values, mask overlays, flags, ratings, keywords or groups, and can edit or undo them like any other edit.
- **Out of scope (pixel-editor territory):** the AI **synthesises pixels that weren't captured**. That covers generative remove, fill or expand; sky replacement; face or body reshaping; relighting by generation; background swaps; compositing; and "prompt to edit" features that regenerate the image.
- **Grey zone (allowed with care):** AI denoise and 2× super-resolution (they restore captured detail rather than invent content), non-generative spot heal and clone (already on the M10 list), and depth-based lens blur (a render of the existing pixels).

Test for any new idea: *could the result be stored as a few numbers or a mask in the develop settings?* If yes, it fits. If it needs a new bitmap made by a model, it doesn't.

## What other editors do (as of November 2026)

Most sources below are vendor blogs or trade press. Vendor claims about accuracy or speed are unverified.

| Product | AI features relevant to a raw editor | Notes |
|---|---|---|
| Adobe Lightroom Classic 16 / Lightroom 10 | Assisted culling (blur, closed eyes, framing) with a Survey view; adaptive presets (auto subject/sky masks plus a look); AI depth masks; autofocus-point overlay; AI blemish removal; batch AI adjustments in the background | "Prompt to Edit" (early access, desktop) regenerates the image with a third-party image model, which is out of scope by our rule. A chat assistant exists only in a mobile preview. [1][2][3][4] |
| Capture One | Smart Adjustments (matches exposure and WB to a reference face across a set), Match Look, AI crop, Snap to Eye, auto dust removal, assisted masking | Models trained on licensed images, not on user work. [5][6] |
| DxO PhotoLab 9–10 | Click/box AI masks, DeepPRIME raw denoise | All AI runs on device. [7][8] |
| darktable 5.6 (open source) | Opt-in AI: click-to-mask (SAM 2.1, SegNext), raw denoise before demosaic (RawNIND), RGB denoise, 2×/4× upscale | ONNX Runtime; models downloaded separately, not bundled; off by default. The closest licence-compatible precedent. [9][10] |
| Aftershoot, Narrative Select, FilterPixel, Evoto | Culling: closed eyes, missed focus, duplicates, best of burst | Aftershoot works offline; Imagen and FilterPixel culling needs the cloud. [11][12] |
| Imagen Intelligent Studio | A personal "AI Profile" learned from the photographer's own past edits; plain-language find-and-edit; manual raw editing | Cloud-based. [13][14] |
| Luminar Neo | Generative erase, face and body AI | Mostly out of scope. [8] |

**Gap:** no mainstream editor offers a language interface whose output is **reviewable slider changes** rather than regenerated pixels. Fixtone's `DevelopCommand` JSON executor (the same path that `pe develop` uses) already provides the target format.

## Candidate features (ranked by value against effort)

| # | Feature | Kind | Approach | Builds on |
|---|---|---|---|---|
| 1 | **Describe an edit:** "warmer, lift the shadows, calm the sky". The proposed slider changes appear as a diff to accept or reject; accepting makes one history step | AI-native | LLM with structured JSON output constrained to the `DevelopCommand` schema; input is the preview, current settings and histogram stats | `DevelopCommand` executor, history (M3) |
| 2 | **Culling assist:** sharpness and closed-eye flags, burst and near-duplicate groups, best-of-group pick, a Survey view | AI-enhanced | Apple Vision face landmarks plus a Laplacian-variance focus measure on face regions; Vision feature prints for similarity; Vision `CalculateImageAestheticsScoresRequest` (macOS 15+) for ranking and its "utility" flag | flags, stacks (M7), thumbnails |
| 3 | **Match across a set:** consistent exposure and WB, keyed to faces or to a reference photo | AI-enhanced | Vision face boxes plus `sample_point` statistics give parameter deltas per photo | `neutral_white_balance`, sync (M3) |
| 4 | **Learn my style:** an Auto button trained on the user's own history | AI-enhanced | Small regressor (image statistics → settings) trained locally on catalog history; no data leaves the Mac | history, settings digest |
| 5 | **Click-to-mask**, depth-range masks, people-part masks (skin, eyes, hair) | AI-enhanced | SAM 2.1 (Apache-2.0) and Depth Anything V2 Small (Apache-2.0) via Core ML; Vision person segmentation | mask stack (M8) |
| 6 | **Adaptive presets:** a preset can carry "subject" or "sky" masks | AI-enhanced | Existing Select Subject / Select Sky, plus the planned trained sky model | presets (M3), masks (M8) |
| 7 | **Natural-language search and smart collections:** "eyes-closed rejects from Tuesday" | AI-native | LLM → smart-collection rule JSON; optional content search with on-device image embeddings; Vision classification and OCR for auto keywords | smart collections (M7) |
| 8 | **Edit coach:** explains what is clipped or off, and suggests changes as a diff | AI-native | LLM over histogram, clipping stats and current settings | M10 readout and clipping |
| 9 | Auto upright and crop suggestion | AI-enhanced | Line detection plus Vision horizon and saliency | M6 follow-up |
| 10 | Raw AI denoise (left out for now, 2026-11-30: see ROADMAP M11) | grey zone | RawNIND-style model via Core ML; check the licence first | pipeline stage before demosaic |

**Explicitly out:** generative remove, fill or expand; sky replacement; face or body warping; relighting; prompt-to-regenerate; background swap.

**Suggested first slice:** #2 and #3 (no language model needed; they reuse Vision and existing core sampling) and #1 (the distinctive AI-native feature).

## Runtime decision: which language model

Features #1, #7 and #8 need a language model. Everything else uses Apple Vision or Core ML and stays free and on device.

| Option | Cost | Privacy | Notes |
|---|---|---|---|
| **Claude API, bring your own key** | Pay as you go (below) | A downscaled preview and the settings leave the Mac | Structured outputs (`output_config.format` with a JSON schema) guarantee a parseable `DevelopCommand`; it accepts images. There is no official Swift SDK, so it would be HTTPS from Swift (or `reqwest` in Rust) |
| Apple Foundation Models | Free | On device | Structured output (`@Generable`) and tool calling. Needs macOS 26 and an Apple Intelligence Mac; the development Mac is on macOS 15 |
| MLX or llama.cpp with a small Apache-2.0 model | Free | On device | Larger download, more to maintain; grammar-constrained JSON |

Estimated cost per "describe an edit" request on the Claude API (list prices, November 2026; about 6k input tokens including a 1024 px preview, and about 1k output tokens):

| Model | Price per million tokens (input / output) | Per request |
|---|---|---|
| Claude Haiku 5.5 | $0.10 / $0.50 | about $0.001 |
| Claude Sonnet 5.5 | $2 / $10 | about $0.02 |
| Claude Opus 5.5 | $4 / $20 | about $0.05 |

Prompt caching of the fixed system prompt and schema lowers the input cost further.

**Recommendation:** put an `EditModel` provider protocol in the Swift shell, so features don't depend on one backend.
- If a paid key is acceptable, ship Claude as the first provider. It is off by default; the key is stored in the Keychain; a spend cap is set in the Anthropic Console; the UI shows the per-request cost and says the preview leaves the Mac. No catalog-wide data (paths, GPS, faces) is sent.
- Add a free on-device provider when macOS 26 is available. That conflicts least with the project's "free" rule.

**Open decision for the owner:** build #1 with Claude first, or wait for an on-device provider.

## Licences and legal

- The product is GPL-3.0-or-later. Model weights are not bundled in the repo: they are downloaded separately, as darktable does, and each one's licence is recorded here before it is used.
  - Usable: SAM 2.1 (Apache-2.0), Depth Anything V2 **Small** (Apache-2.0).
  - Avoid: Depth Anything V2 Base and Large (CC BY-NC 4.0, non-commercial).
  - Check before use: RawNIND models, MobileCLIP.
- Training "Learn my style" on the user's own photos and edits, locally, raises no copyright or data-protection issue (UK GDPR household exemption; the photos are the user's own).
- Algorithms and approaches come from public papers and vendor documentation only.

## Design-pass jobs (when a feature is built)

- `/prototype`: the describe-edit diff sheet and the Survey view.
- `apple-design`: sheet presentation and the motion of the diff.
- `emil-design-eng`: accept and reject affordances, plus hover and press states.
- `break-ui`: long prompts, empty and 1,000-photo bursts, and a model that returns nothing usable.
- `choreograph` and `animate`: staged slider movement when an AI edit applies.
- `review-animations`: a check after building.

## Sources

1. Imagen AI, "Adobe MAX 2026: Every Lightroom Announcement" (vendor blog): https://imagen-ai.com/post/adobe-max-2026-lightroom/
2. Newsshooter, "Adobe releases Lightroom Classic 16.0 and Lightroom 10.0": https://www.newsshooter.com/2026/11/10/adobe-releases-lightroom-classic-16-0-and-lightroom-10-0-glow-vectorscope-ai-depth-masks-and-tethering-on-lightroom-desktop/
3. Digital Camera World, "Adobe has quietly added an experimental Prompt to Edit tool": https://www.digitalcameraworld.com/photography/photo-editing/nano-banana-is-now-inside-lightroom-adobe-has-quietly-added-an-experimental-prompt-to-edit-tool-that-regenerates-images-inside-lightroom
4. Fstoppers, "Lightroom Classic February 2026: Firefly and smarter culling": https://fstoppers.com/lightroom/lightroom-classic-february-2026-update-firefly-webp-and-smarter-culling-900377
5. Capture One, "Assisted editing": https://www.captureone.com/explore-features/assisted-editing
6. Fstoppers, "Capture One's AI update": https://fstoppers.com/artificial-intelligence/capture-ones-ai-update-faster-retouching-less-hassle-701285
7. PetaPixel, "DxO releases PhotoLab 10": https://petapixel.com/2026/09/01/dxo-releases-photolab-10-with-ai-add-ons-masking-and-color-grading-updates/
8. Digital Camera World, "DxO PhotoLab 9 debuts AI-powered masking": https://www.digitalcameraworld.com/tech/software/dxo-photolab-9-debuts-ai-powered-masking-in-new-era-of-raw-photo-editing-software
9. darktable, "darktable 5.6.0 released": https://www.darktable.org/2026/06/darktable-5.6.0-released/
10. darktable 5.6 manual, "AI overview": https://docs.darktable.org/usermanual/5.6/en/special-topics/ai/overview/
11. Aftershoot, "Best culling software in 2026" (vendor blog): https://aftershoot.com/blog/best-culling-software/
12. Imagen AI, "Best AI photo culling tools" (vendor blog): https://imagen-ai.com/valuable-tips/best-ai-photo-culling-tools-photographers/
13. PetaPixel, "Imagen's new Intelligent Studio": https://petapixel.com/2026/09/29/imagens-new-intelligent-studio-aims-to-rethink-how-photographers-edit/
14. Imagen, "Intelligent Studio" (vendor page): https://imagen-ai.com/intelligent-studio/
15. Apple, Vision `CalculateImageAestheticsScoresRequest`: https://developer.apple.com/documentation/vision/calculateimageaestheticsscoresrequest
16. Apple, Foundation Models framework: https://developer.apple.com/documentation/foundationmodels
17. Apple Newsroom, "Foundation Models framework" (September 2025): https://www.apple.com/uk/newsroom/2025/09/apples-foundation-models-framework-unlocks-new-intelligent-app-experiences/
