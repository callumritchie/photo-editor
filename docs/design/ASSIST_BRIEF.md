# Assist (M11): design brief for prototyping

This is the brief for the three Stage 0 prototype boards (A: Assist core, B: Library, C: Develop and masks).

The style is the Fixtone Design System: dark Floating, glass over the flat `#161618` canvas, sentence-case labels, and the one-accent rule (safelight amber `#FF8A2B`). Token names below are the ones in `DesignSystem/Tokens.swift` (`FX.C`, `FX.M`, …).

**Boundary:** AI output is always parameters, masks, metadata or rankings that the user can see, edit and undo. AI never produces new pixels.

## Principles for every AI surface (apple-design, emil-design-eng)

- **Agency:** AI *proposes*, and the user *accepts*. Nothing changes a photo until Apply, and a single ⌘Z undoes it. Culling never rejects on its own; it flags and suggests.
- **Responsibility:**
  - Any feature that sends data off the Mac (Claude) shows a small "Sends a preview to Claude" note the first time and has a visible privacy line in Settings.
  - The cost is shown next to the action, not hidden in Settings.
- **Material hierarchy:**
  - The Ask panel and the diff sheet are glass panels over the photo (non-blocking, **no scrim**), because the user keeps looking at the photo.
  - The AI Settings pane is a standard opaque Settings window.
  - Never stack glass on glass: the diff sheet replaces the Ask panel, it doesn't sit on top of it.
- **Feedback kinds:** status (the analysis progress pill), completion (an applied toast with Undo), warning (the spend cap is near), error (an inline message in the panel, never an alert).
- **Reduced Motion:** every move becomes a crossfade.
- **Reduced Transparency / Increase Contrast:** glass becomes `FX.C.surface3` with `FX.C.borderStrong`. These already exist through `DevFlags` (`PE_REDUCE_TRANSPARENCY`, `PE_INCREASE_CONTRAST`), and every board needs one frame in each.
- **Colour:**
  - The accent marks *the one thing to do next* (Apply, the best-pick crown).
  - AI-suggested values use `FX.C.accentSubtle` as a row highlight, not a second accent colour.
  - Status badges on thumbnails use the existing semantic tokens (`warning` for soft focus, `textPrimary` on a dark chip for eyes closed). They don't use the accent.
- **Numbers:** always `FX.T.value` (monospaced, tabular). Format money with `NumberFormat` and two decimals; costs below a cent read "<$0.01".

## Board A: Assist core

> **Decided 2026-11-30: "On the sliders"**, picked from three prototypes (Command bar, On the sliders, Conversation) in the design artifact https://claude.ai/artifact/2ZVtkzeDanVm3vJftSHBFM. It replaces the separate Ask panel and diff list described in A1 and A2 below.
> - **Ask field:**
>   - A pill field at the top of the inspector (✦ icon, "Describe an edit…", ⌘K hint). ⌘K and the toolbar Ask button only move focus to it; there is no panel, so nothing opens or closes.
>   - While Claude is thinking, the field gets an amber edge and a one-line "Reading the photo…" with Cancel underneath.
>   - Errors (no key, offline, refusal, nothing to change) show inline under the field.
> - **Suggestions live on the sliders:**
>   - Each suggested change is an amber ghost thumb on its own slider, joined to the current thumb by a faint amber line, with the proposed value in the value slot (`#FFB27A`) and a ✓ toggle at the end of the row.
>   - Section headers show "2 suggestions". Sections with no suggestion drop to 45% opacity.
> - **Changes with no slider in view** (mask-local, colour mixer, crop) are listed in an "Also changes" block in a sticky bar at the bottom of the inspector. The bar also holds "5 of 6 suggestions", the cost chip, Discard (esc) and Apply n (↩).
> - **The before/after divider** goes on the photo while suggestions are showing.
> - **Apply:** the ghosts disappear, the real thumbs slide into place with the stagger in the Motion table, and a toast with Undo appears.
> - **Every feature that proposes settings uses this same pattern** (coach, match across a set, learn my style, fitted presets, auto crop and perspective). It is built once as a slider "proposal" state plus the bottom bar, instead of a separate diff sheet.
> - **Risks to design for** (from the prototype): long proposals spread across a scrolling panel, and mask changes are easy to miss. So the bar needs "Next suggestion" (↓ from the Ask field scrolls to it), and a mask's suggestions must also show on its pin in the Masks panel.

> **Decided 2026-11-30, the rest of Board A** (the user: "in the sections, settings and pill look fine"):
> - **Edit coach: "In the sections".** Each observation is one line under the header of the section it affects, with an eye button that shows its evidence on the photo (clipping colours or an outline). Its suggestions use the same ghost-thumb proposal and bottom bar. The trigger is "What would improve this?" on the histogram, and the same text in the Ask field. When nothing stands out, one line under the histogram says so.
> - **Settings › AI and the analysis pill** are accepted as prototyped (the Settings and Pill boards).
> - **For everything still open, the user delegated:** "go with the most reliable and scalable option". Boards B and C below are decided on that basis rather than prototyped; see "Decisions for Boards B and C".

### 1. Ask panel (⌘K in Develop; also from the toolbar ✦ button)
A Spotlight-style field anchored at the top-centre of the photo area, 520 px wide.
- **States:**
  - empty, with a placeholder ("Describe an edit… e.g. warmer, lift the shadows");
  - typing;
  - thinking: a **skeleton/shimmer** on the result area, the field stays editable, Esc cancels the request;
  - result: the panel becomes the diff (A2);
  - error: an inline line with Retry, for 429/529, offline, or timeout;
  - **no key**: a one-line "Add a Claude API key in Settings → AI" with an Open Settings button;
  - **refusal**: "Claude couldn't suggest an edit for this. Try rephrasing.";
  - the model doesn't understand: "No slider changes match that."
- **Recent prompts:** up to 5, which ↑/↓ fill into the field.
- **Motion:** it is opened from the keyboard (⌘K), hundreds of times a day, so it has **no open or close animation**. It appears and disappears instantly (emil-design-eng: never animate keyboard actions; Raycast does the same).
- **Footer:** model name (e.g. "Opus 5.5") · estimated cost "~$0.05" · a privacy dot.

### 2. Suggestion diff (shared by Describe, Coach, Match, Learn-my-style, Auto crop, Fitted presets)
- **Header:** the source ("From: 'warmer, lift the shadows'" / "Edit coach" / "Matched to DSC_0412" / "Your style, 12 similar photos").
- **Rows:** one per changed parameter: [toggle] Section › Name, old value → new value, signed delta chip. The toggle is on by default. A row's hover previews just that row.
  - Rows are grouped by panel section in inspector order, so the mapping is spatial (the order matches the Develop panel).
- **Before/after slider** on the photo: a draggable divider for comparison, plus `\` to toggle, which matches the existing before/after key.
- **Footer:**
  - Apply (accent, ↩);
  - Discard (Esc);
  - "Edit sliders" (applies the changes and scrolls to the first changed section);
  - a cost chip ("$0.03 · Opus 5.5", or "on device" for local features).
- **Empty diff:** "Nothing to change. This already matches."
- **Press states:** buttons scale to 0.97 with `FX.M.press`. Row toggles respond on mouse-down.

### 3. Edit coach card
- Opened by "What would improve this?" (in the Ask panel, or a button at the bottom of the histogram).
- Contents: up to 3 short observations, each tied to evidence ("Highlights clip on 2.1% of the sky" with a link that turns on the clipping overlay), then a diff with the suggested fixes.
- It is never an essay: each observation is one line of at most 90 characters.

### 4. AI Settings pane (Settings window → AI tab)
- **Claude:**
  - the key field (shown masked as `sk-ant-…a1F3`) with Test and Remove;
  - a model picker: Opus 5.5 (best, ~$0.05 a request), Sonnet 5.5 (~$0.02), Haiku 5.5 (~$0.001);
  - "Spent this month $0.37" with a link to the Anthropic Console to set a cap;
  - a privacy text block.
- **On-device models:** rows of name, purpose, size, licence and a state (Not downloaded / Downloading 43% / Ready / Update). Examples: "Click-to-mask (SAM 2.1, Apache-2.0, 180 MB)" and "Depth (Depth Anything V2 Small, Apache-2.0, 99 MB)".
- **Analysis:** an on/off switch for background analysis, "Analysed 4,812 of 5,000", and Re-analyse.

### 5. Background analysis pill
- A small pill in the toolbar: "Analysing 412 / 5,000".
- It shows a determinate progress ring, never a spinner.
- Hover gives a popover with Pause.
- It hides itself 2 s after finishing.

## Decisions for Boards B and C (reliable and scalable)

The rule used: every surface reuses an existing engine (the grid, stacks, the auto-collection query, the mask stack, the slider proposal) instead of adding a parallel one. Each must work at 120,000 photos, with nothing computed on the main thread.

**Library (B)**
- **Analysis data is one catalog table, queried like any other field.**
  - Badges, AI filters, natural-language collections and Lineup all read it through the existing rule engine (`rules.rs`).
  - New rule fields: eyes closed, soft focus, faces, aesthetics, analysed, label, text in photo.
  - The FilterBar's AI filters are ordinary rules, so they combine with every other filter for free.
- **Badges:** at most two, plus a "+n" chip, drawn in `ThumbCell` from the same row data as flags. No motion.
- **Bursts become stack proposals, not header rows in the grid.**
  - Header rows would break the uniform, virtualised grid.
  - Instead, Library → "Find Similar Shots…" groups photos (feature-print distance plus capture-time gap) and shows a sheet: "37 groups, 412 photos. Stack Them / Review in Lineup".
  - Stacking uses the existing stacks (M7), with the best pick as the cover.
  - The best pick carries the crown badge.
- **Lineup:** a new `ViewMode` (`N`) that tiles 2–8 photos with the existing renderer.
  - Keyboard only in v1 (P/X/U, ←/→, ⌫); X removes instantly and the others reflow.
  - Drag-to-reorder is deferred: it adds risk and no culling value.
- **Natural-language collections:** the model's output is a `RuleSet`. It is validated by the same parser as hand-made rules and shown as editable rows in the existing `RulesEditor`, with a live count from the real query. Invalid output is rejected, never shown.
- **Match across a set:** a sheet, not the slider proposal, because a proposal on one photo's sliders can't show 400 photos.
  - It has a reference picker and a per-photo summary list with toggles.
  - Apply makes one history step per photo through the existing develop executor.

**Develop and masks (C)**
- **Click-to-mask:**
  - The image encoder runs once, when the tool is opened, with progress shown in the mask panel.
  - Clicks only send prompts to the cheap decoder, so each click is fast and there is no hover preview while the encoder is still running.
  - Include and exclude points can be edited.
  - The result is stored as an ordinary raster mask component.
- **Distance range:** uses the same range control as the existing brightness-range and colour-pick masks, on a depth map stored as a raster. There is no new control type.
- **People parts:** only what Apple Vision provides reliably on device: Person, Face, Eyes, Lips (from person segmentation and face landmarks). Body skin, hair and clothes are deferred until there is a licensed parsing model.
- **Fitted presets:** a `Semantic{kind}` mask component that is resolved to a raster per photo when the preset is applied. The preset list shows an "fits" glyph.
- **Auto crop and perspective:** proposals in the Crop section using the slider pattern (angle, aspect and perspective mode as ghosts), plus a dashed ghost rectangle while the crop tool is open.
- **Learn my style:**
  - "Auto (my style)" produces an ordinary slider proposal.
  - It is enabled from 20 edited photos, and shows a confidence chip ("based on 12 similar photos").

## Board B: Library

1. **Grid badges**, at the bottom-left of the thumbnail and at most 2 visible (the rest go in a "+1" chip):
   - eyes closed (an eye-slash glyph);
   - soft focus (a blur glyph, `warning`);
   - best of group (a crown, accent, the only accent use in the grid);
   - "similar ×6" stack hint.

   Badges must not cover the existing flag, rating or label chips (see `ThumbCell`, `Views.swift:329`).
2. **Burst groups:** a group header row ("Burst · 14 photos · 2.3 s", "Best: DSC_0412", buttons Stack them / Open in Lineup / Dismiss). Stack them uses the existing stacks.
3. **Lineup view** (a new `ViewMode`, key `N`): 2–8 photos fill the area at maximum size; the focused one has a 1 px `textPrimary` ring.
   - Keys: P pick, X reject, U unflag, ←/→ focus, ⌫ removes from the lineup.
   - **Removed photos leave instantly, and the others reflow with a layout animation.** The removed photo must be taken out of the layout immediately, so the gap closes while it fades (choreograph: "an element that leaves must stop taking up space").
   - Each photo shows face crops with eye and focus badges (toggle with `F`).
4. **FilterBar AI filters:** Eyes closed, Soft focus, Best picks, Has faces, Not yet analysed.
5. **Natural-language auto collection:** in the New auto collection sheet, a text field "Describe the photos…".
   - The result is shown **as the normal rule rows** (the existing `RulesEditor`, which can be edited) plus a live count ("214 photos").
   - The language model never hides the rules.
   - Cost chip.
6. **Match across a set:** select photos, then Photo → Match exposure and colour.
   - A sheet lets you pick a reference (by default the photo selected most recently) and "Match faces" or "Match whole photo".
   - It then shows a per-photo list with small diff summaries ("+0.4 EV, 5200 K → 5450 K") and toggles, then Apply to 23 photos.

## Board C: Develop and masks

1. **Click-to-mask (Masks panel → "Object")**:
   - Hovering shows the segment under the pointer as a soft overlay (mask preview).
   - A click adds an include point (a filled dot); ⌥-click adds an exclude point (a ring).
   - Points can be dragged; dragging a point off the photo, or Delete, removes it.
   - The mask edge is shown with **marching ants**, matching the existing mask overlay convention.
2. **Depth-range mask:** two handles over a small depth histogram ("near ↔ far"), with feather on the handle edges and a live overlay while dragging.
3. **People parts:** checkboxes under Subject: Face skin, Body skin, Eyes, Lips, Hair, Clothes. Each person found gets a chip ("Person 1", "Person 2") and "All people".
4. **Fitted preset marker:** in the preset list, a small "fits" glyph on presets that contain subject, sky or person masks. The hover preview shows the masks being recomputed for this photo.
5. **Auto crop and perspective suggestion:**
   - a **ghost overlay**: a faint dashed crop rectangle plus a straightened horizon line;
   - a chip "Suggested: 4:5, level horizon (−1.2°)" with Apply and Next suggestion;
   - Perspective options (level, or level plus verticals), each previewed in the diff.
6. **Learn-my-style card:**
   - "Auto (my style)" sits next to the existing Auto in the Tone section and shows a small confidence meter ("High: based on 12 similar photos you edited") with thumbnails of the nearest examples.
   - Below 20 edited photos it says "Edit 8 more photos to train your style".

## Motion and choreography

| Moment | Lead | Support | Timing | Relationship |
|---|---|---|---|---|
| **Apply a diff** | The diff panel closes at once (keyboard ↩ or a click, so no exit animation) | The changed sliders **tween** from old to new values in inspector order, **staggered 0/30/55/75/90 ms** (shrinking gaps, not uniform); 220 ms `FX.M.easeOut`; at most 5 rows stagger, the rest move with the last | The photo re-renders as the values move (renders already stream) | Sliders and photo move **together**; the toast with Undo **fades in** as the last slider lands |
| **Discard** | The panel disappears at once | — | — | Nothing else moves |
| **Lineup enters** (`N`) | The keyboard toggle is instant: no shared-element transition from the grid (it's used often) | — | — | — |
| **Lineup reject** (X) | The photo fades out, 150 ms | Neighbours reflow (layout animation, 200 ms `FX.M.easeOut`) | Start at the same moment | **Together** (the photo is taken out of the layout immediately) |
| **Burst → stack** (a click) | Thumbnails fold into the cover (translate + scale 0.95, 200 ms) | The grid closes the gap | Together | The cover gets a "×14" chip that fades in |
| **Badge appears** (from analysis) | **No motion** | — | — | Badges update often and in bulk |
| **Analysis pill** | Fades in after 0.5 s of work (so it doesn't flash) and out 2 s after finishing | — | — | — |
| **Ghost crop** | Fades in 200 ms at 40% opacity | — | — | — |

**No motion (remove-animations rule, applied up front):**
- keyboard culling (P/X/U, arrows) in the grid;
- badge updates;
- opening and closing the Ask panel;
- hover segment previews (they follow the pointer 1:1);
- the depth histogram redraw.

## Gestures (gestures skill)

- **Mask points:**
  - Placing a point is a click: feedback on mouse-down, committed on mouse-up.
  - Dragging a point tracks the pointer 1:1 (no easing), after a 3 px threshold so a click doesn't nudge it.
  - Esc during a drag returns the point to where it started.
  - Dragging off the photo removes the point, shown by the point fading to 40% once the pointer is outside.
- **Depth handles:** track 1:1 with no momentum, rubber-band at 0 and 1, and ⌥ for fine adjustment (×0.25), matching the existing slider behaviour.
- **Lineup:** drag-to-reorder, where the others shift to make room. **No flick-to-reject**: on a Mac with a mouse, X is the gesture, and a swipe reject would add an unnecessary accidental-reject risk.
- **Before/after divider:** tracks 1:1 and stops hard at the edges (it shows a value, not a physical object).

## Worst cases each board must show (break-ui)

| Surface | Worst case |
|---|---|
| Ask panel | A 400-character prompt; a Polish/Japanese prompt ("ociepl trochę i rozjaśnij cienie", "少し暖かく"); an emoji prompt; no key; offline; 529 overloaded; a refusal; the second request while the first is still thinking |
| Diff | 1 row; 38 rows (scrolls, with sections collapsed after 12); a value at its limit (Exposure +5.00); a mask-local change ("Mask 3 › Sky › Exposure"); the same value proposed (dropped, not shown); cost "<$0.01" and "$0.31" |
| Coach | No problems found; three long observations; a photo with no histogram yet |
| Settings | Key invalid; key valid but out of credit; "Spent this month $0.00" and "$128.40"; a model download failed at 97%; 0 B free disk |
| Badges | All four on one thumbnail at the smallest grid size (88 px); a non-photo (screenshot flagged as utility) |
| Bursts | 1-photo "group" (not shown as a group); a 60-photo burst; two bursts back to back |
| Lineup | 1 photo; 8 portrait and landscape photos mixed; a photo with 30 faces (badges collapse to "28 of 30 eyes open"); 0 faces |
| NL collection | A query with no result (0 photos); an impossible rule ("photos taken tomorrow"); a query that maps to 9 rules |
| Match | 1 photo selected (disabled, with the reason); 400 selected; reference with no face while "Match faces" is chosen |
| Click-to-mask | Point on a black, clipped area; 20 points; a thin subject (a bicycle wheel) |
| Learn style | 0 edited photos; 19 edited; 4,000 edited; low confidence |
| Pill | 1 of 1; 48,000 of 120,000 |

## Effect names to use in prompts (animation-vocabulary)

| Effect | Name |
|---|---|
| Sliders moving one after another | **stagger** of value **tweens** |
| AI thinking | **skeleton/shimmer** |
| Suggested crop | ghost overlay with a dashed outline, **fade in** |
| Mask edge | **marching ants** (the line-drawing family) |
| Burst into stack | **layout animation** + scale/translate into the cover |
| Lineup reflow | **layout animation** |
| Before/after | **before/after slider** (a clip-path wipe) |
| Badges | none: they appear without animation |

## Assist v2: select, ask, refine, compare (decided 2026-12-01)

Board: "Assist v2 · All together" (Claude Design artifact, private), with the four studies it combines (A select and ask, B chips and follow-ups, C markers, D compare). The user picked the popover at the selection and took the recommended combined model.

**One model**
- **One thread and one proposal per photo.** A slider prompt, a selection prompt, the coach and follow-ups all feed it. A follow-up returns the whole proposal again (from the photo's settings), so "Crop around it" after "Make this the focus" keeps the masks and adds the crop. The thread stays after Apply; Discard or New clears it.
- **The popover starts, the inspector continues.** Asking from the popover closes it; the turn appears in the thread with the selection's name. Follow-ups, Subtler, Stronger and Amount live in the inspector.
- **One answer, three places:** ghost thumbs on sliders; "Also changes" (a mask on the selection, a mask around it, a crop) at the top of the sections, each with a tick; numbered markers on the photo linked to their lines.
- **Compare follows the work.** Suggestions arriving turn Split on (now | suggested); Apply or Discard restores the previous mode. Otherwise Split is original | edited; `\` shows the uncropped original.
- **One drag surface.** A drag selects; a drag starting on the divider moves it; a click without a drag narrows a selection or zooms to 1:1.
- **Esc peels one layer:** open note → popover → selection → suggestions → compare.
- **Amount** scales slider deltas and mask amounts, not the crop (on or off).
- **Keys:** `[` `]` narrow/widen · ⌘K ask · ↩ sends (or applies, with the field empty) · Esc · `\` original · `Y` split · `M` markers. No select mode or S key: dragging selects.

**Selections:** SAM box prompt; its three nested masks are Whole · Part · Detail; a click inside narrows to the part under the pointer, ⇧/⌥-click add and subtract; Face, Eyes and Lips when there are faces; ⌥-drag keeps a plain box (a soft ellipse mask). The mask image stays in memory until Apply saves it.

**Claude's side:** a selection adds `local`, `inverse` and `crop` to the answer schema. Crops keep the preview's shape unless the prompt names one, centre on the selection for centre requests, and are moved (not shrunk) back inside. Clipping notes are placed at the densest measured clipping, not Claude's guess.

**Layout limits (break-ui):** the Ask area keeps to 40% of the inspector and its thread scrolls (newest at the bottom), so Apply and the filmstrip stay on screen with a ten-request thread; "Also changes" rows clamp to two lines with the full text on hover; markers keep clear of the compare labels and the selection label.

**Motion:** markers enter once per answer (0/40/70 ms, 180 ms strong ease-out from 0.9; a fade with Reduce Motion) and reappear instantly with M; popovers and notes grow from their anchor (0.96 → 1, 160 ms); the divider tracks 1:1 and stops hard at the edges; keyboard toggles never animate.

**Performance:** new Assist views take values and are Equatable, so a slider tick that only changes settings skips them; the before image renders from the committed settings. `PE_PERF_OFF` switches pieces off for bisection.
