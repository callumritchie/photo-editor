# Demo reel

A silent reel of about two minutes of Fixtone, in 16:9 (README, GitHub) and 1:1 (LinkedIn), made with
[Remotion](https://www.remotion.dev/) (free for individuals).

1. **Capture** the app's own frames: `scripts/capture-demo.sh` (needs `scripts/fetch-samples.sh` first).
   The app plays each scene itself (`PE_DEMO`, `app/Sources/PhotoEditor/DemoCapture.swift`) on a throwaway
   library and writes `public/frames/<scene>/frame_NNN.png` plus `timeline.json` (where the controls are, so
   the drawn cursor and the camera can aim at them). Re-take one scene with `scripts/capture-demo.sh <scene>`.
   The presets scene uses preset files you point at: `DEMO_PRESETS=<folder> DEMO_PRESET_FOLDER=<group>
   DEMO_PRESET_NAMES="<name A>,<name B>"`.
2. **Render**: `npm ci`, then `npm run render` (writes `out/fixtone-reel-16x9.mp4` and `out/fixtone-reel-1x1.mp4`,
   no audio track) and `npm run poster`. `npm run studio` previews and scrubs the timeline.

The AI assist scenes replay real Claude answers saved in `scripts/fixtures/` (no request is made): the
conversation on the boat (`demo-boat-1…4.json`: an ask, two follow-ups and Try on its first suggestion) and
"Make this the focus" on the selected canoe (`demo-canoe.json`). They were made by running those prompts as
eval cases (`pe eval run --live --dir <scratch>`), so they are ordinary answers, not written by hand.
Auto (my style) runs on a second throwaway library whose copies carry one consistent look; the photo it
predicts for has no copies of its own. Captions and titles are set in SF Pro Display, so render on a Mac.
Frames and renders are not committed.

**Culling photos.** The culling beat needs a session of people, which the CC0 raw samples don't have. Point
`DEMO_EXTRA` at a folder of openly licensed JPEGs (the reel uses eight studio portraits by cottonbro studio on
Pexels, credited on the end card) kept in `demo/local-photos/`, which git ignores. Pexels strips capture
times, so the capture script gives those photos times a few seconds apart, in shot order, in the throwaway
library only; without times, Find Similar Shots can't group them. What the reel shows (one similar group,
three soft-focus photos) is what the app's analysis found on them. Their closed-eyes frame scores 0.30 for
"eyes open", just above the 0.25 cut-off, so it isn't flagged: a candidate for tuning, not changed for the demo.

**Library and soft focus.** Both are scripted in the grid (`PE_DEMO=library|softfocus`): the library scene
rates, flags and labels one photo, then filters by rating and by flag; the soft-focus scene shows the session,
then turns on the Soft focus filter.

**Typing.** The Assist prompts are typed into the field a few characters per frame (`demoTyping`, demo only),
and the real thinking state shows before each saved answer lands.

**Auto (my style).** With `DEMO_PRESETS` set, the style library's copies all carry one of your presets
(`DEMO_STYLE_PRESET`, default the second of `DEMO_PRESET_NAMES`), so the learnt look is plain to see; the
target photo (`STYLE_TARGET`) has no copies of its own.

**Selection.** With `DEMO_EXTRA` set, the selection scene uses a portrait and narrows with the named parts
(Face, Eyes, Lips, from on-device face landmarks), which read more clearly than segmentation levels. Its two
answers (`demo-portrait-focus.json`, `demo-portrait-part.json`) were made like the others, as eval cases.

**Settings.** The Settings beat uses `PE_SHOW_SETTINGS` with `PE_NO_KEYCHAIN=1`, so the capture never reads
the Keychain (no access dialog, and no saved key can reach a recording).

**Design system.** The "How it's built" beat reads every token straight from `docs/design/tokens.json`
(colour, space, radius, shadow, size, type), so it can't drift from the file. Its components are the app's
own SwiftUI gallery (`PE_GALLERY=1`), captured in three strips (`PE_GALLERY_SCROLL`, since a window can't be
taller than the screen) and cut into one tile per component by `scripts/gallery-tiles.py` (needs Pillow).
