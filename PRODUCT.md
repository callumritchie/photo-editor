# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

Fixtone is a native **macOS** app (SwiftUI shell, Rust core), not an iOS app. `ios` is recorded only because it is the closest Apple-native value Impeccable offers: follow its HIG, SwiftUI and system-font guidance. Touch-only rules (tab bars, 44 pt touch targets, edge-swipe back, safe areas) don't apply. Mac conventions do: pointer and hover, keyboard shortcuts, menus, resizable windows, Settings (⌘,).

## Users

- **Primary user:** the author, a photographer editing their own raw files on a Mac (an M1 MacBook Air with 8 GB is the reference machine). The job: import, cull, edit and export their photos, judging colour and tone on screen. They are the only real user.
- **Second audience:** readers of the project's case study and README, mainly designers and engineers judging the craft, the AI design and the engineering. They see it through the README, screenshots and the code, not by running it.
- There are no customers and no commercial plans.

## Product Purpose

A non-destructive raw photo editor and photo library for macOS. The originals stay where they are; every edit is stored as instructions in the library. It exists as a personal, non-commercial project, built in the open for learning and now shared as a case study. Success means the author prefers it for their own editing, and the case study shows careful, honest work.

## Positioning

**AI that edits with sliders, not pixels.** AI in Fixtone only returns things you can see, adjust and undo: slider values, masks, flags, groups and rankings. It never generates or replaces pixels.
- What the Mac can do runs on the Mac for free: Apple Vision, and Core ML models downloaded on request.
- Claude is used only when you ask, with your own API key, and every answer is reviewed before Apply, as one undo step.
- This sits inside a calm, neutral darkroom built for judging colour.

## Operating Context

- **The editing loop:** import a folder, then cull in the Library (ratings, flags, labels, Lineup, Find Similar Shots), then edit in Develop (sliders, masks, crop, presets), then export. Heavy keyboard use.
- **Assist loop in Develop:**
  - describe an edit, or ask what would improve the photo;
  - review the suggestions on the sliders, the before and after split, and the notes on the photo;
  - refine with follow-ups or Amount;
  - Apply or Discard.
- **Evals:** Assist's answers are evaluated with `pe eval` (46 cases, code-only checks, a local review app). Real requests are logged locally for later review.
- **Case study:** the case study is read on GitHub (README, screenshots, docs) and in shared artifacts.

## Capabilities and Constraints

- macOS 14+, Apple silicon. Rust core (raw decode, CPU reference pipeline, GPU pipeline on Metal, SQLite catalog, export) behind a C interface; SwiftUI app.
- **Budget and privacy:**
  - No spending beyond the author's own Claude API use. Cost per request is shown.
  - Nothing is sent until asked; file names and locations are never sent.
  - The key lives in the Keychain.
- **Legal:**
  - Must stay lawful in the UK.
  - GPL-3.0-or-later.
  - Only original or openly licensed code, data and models.
  - Interoperability facts only from permitted sources (`INTEROP.md`).
  - Test photos are CC0 samples.
- **Terminology is Fixtone's own and must be kept:** Library and Develop, Lineup, the single-photo view, versions, auto collections and collection groups, "Definition & Color", Color Mode, Lens Profile, Fix Verticals, fitted presets, and the masks Brightness Range, Colour Pick, Subject, Sky, Object and Distance Range. Don't borrow other editors' feature names.
- **Performance:** measured numbers only (`docs/PERF.md`). Slider drags don't yet keep up with 120 Hz on the reference machine, especially with Assist suggestions showing; this is an open item.
- **Undecided:** whether Fixtone will ever be released to other people.

## Brand Commitments

- **Name and assets:** Fixtone. The darkroom fixer plus tone. Mark, wordmark and app icon are in `docs/design/brand/` (rules in `BRAND.md`).
- **Tagline:** "Fix the tone. Keep the original."
- **Voice:** plain, specific and calm, as a printer in the darkroom would talk. Say what happened, then what to do next. No exclamation marks, apologies or emoji.
- **Visual system:** the existing system in `DESIGN.md` and `app/Sources/PhotoEditor/DesignSystem/` is binding: dark only, a neutral surround for judging colour, one amber accent, floating panels that never sit over the photo.

## Evidence on Hand

- **Screenshots** in `docs/images/` (rendered from CC0 samples by `scripts/readme-shots.sh`). `assist.png` uses a real Claude answer saved in `scripts/fixtures/`.
- **Measured performance** in `docs/PERF.md`. **Eval runs, failure modes and audit** in `evals/FAILURES.md`. **Design audit and before/after** in `docs/design/`.
- **Absent:** there are no users other than the author, no testimonials, no press, no download numbers and no benchmarks against other editors. Don't invent any.

## Product Principles

1. **AI suggests; you decide.** Every AI result is inspectable and undoable, and nothing applies without Apply.
2. **The photo comes first.** Nothing glassy or decorative sits on it; the interface recedes so colour can be judged.
3. **Measured, not claimed.** Numbers in docs and UI come from measurement or evals, with their conditions.
4. **Local and frugal by default.** Do on the Mac what the Mac can do; cloud requests are explicit, capped and costed.
5. **Fixtone's own words.** Plain language and Fixtone's own vocabulary throughout.

## Accessibility & Inclusion

- Respect Reduce Motion and Reduce Transparency: every animation is gated, and solid fallbacks are used.
- Every action has a keyboard path.
- Text stays readable on the dark surround.
