# Demo reel

A 90-second, silent reel of Fixtone, in 16:9 (README, GitHub) and 1:1 (LinkedIn), made with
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
