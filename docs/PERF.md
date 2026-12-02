# Performance log

Measured numbers behind the README's Performance section. Add a dated entry whenever a number is re-measured; never edit an old one.

## 2026-12-02

**Machine:** MacBook Air, Apple M1 (4 performance + 4 efficiency cores), 8 GB, macOS 15.7.3. **Conditions:** other apps open (Terminal, an editor, a Claude session). Load average 4–8 during the runs, so these are everyday rather than best-case numbers.

**Photo:** `fixtures/raw/Pentax-K-1.pef`, 7360 × 4912 (36.2 MP), CC0 sample. Previews are 2048 × 1367.

### GPU render per update

Command: `cargo run --release -p pe-gpu --example bench -- fixtures/raw/Pentax-K-1.pef 2048`, run three times. Each value is the best of 10 renders; the table gives the range across the three runs.

| Settings | ms |
|---|---|
| Defaults | 5.1–5.5 |
| Shadows / highlights | 9.4–10.5 |
| Clarity only | 9.6–10.0 |
| Texture only | 10.9–12.2 |
| Dehaze only | 16.1–18.2 |
| Three masks (radial, linear, colour) | 10.8–11.2 |
| Noise reduction + sharpening | 36.0–37.4 |
| All local and colour controls | 39.6–40.4 |

Upload of the 2048 px preview: 135–220 ms (once per photo). First render including warm-up: 6–10 ms.

### CPU reference

Command: `cargo run --release -p pe-pipeline --example bench -- fixtures/raw/Pentax-K-1.pef 2048`. Runs 2 and 3 (run 1 overlapped a build):

| Step | ms |
|---|---|
| Decode | 416–435 |
| Prepare 2048 px preview | 46–49 |
| Preview render, defaults | 29–31 |
| Preview render, shadows / highlights | 65–66 |
| Full-size demosaic | 1,357–1,545 |
| Full-size render (shadows / highlights) | 1,919–2,055 |

### Slider drag in the app (main thread)

Harness: `PE_PERF_DRAG=720` moves Exposure 720 times on a 1/120 s timer (`app/Sources/PhotoEditor/Develop.swift`) and records the gap between main-thread ticks. Setup: release build, 1440 × 900 window, the photo above in Develop, a throwaway library of the 13 samples (analysis already finished). Three runs each:

| State | p50 ms | p95 ms | Ticks over 16.7 ms (of 719) |
|---|---|---|---|
| Assist idle | 13.8 / 14.2 / 14.6 | 19.9 / 19.9 / 21.7 | 235 / 256 / 289 |
| Assist suggestions on screen (split, notes, chips) | 17.8 / 24.4 / 27.9 | 28.6 / 52.0 / 65.1 | 431 / 614 / 641 |

At 120 Hz the budget is 8.3 ms, so neither state keeps up with a 120 Hz drag on this machine. With Assist idle the photo updates about 70 times a second. With suggestions showing it is noticeably slower, and the runs vary a lot: this is the open item from the Assist v2 perf pass (`67280ca`), which could only settle the idle case.

### Before and after, from earlier commits

Each pair was measured on the same day and machine (M1), with the method in the commit message. The pairs can't be compared with each other or with the 2026-12-02 numbers: load, preview size and features differ.

| Change | Before | After | Measured |
|---|---|---|---|
| Develop pipeline moved to the GPU (9 MP preview of a 36 MP raw) | 108–201 ms on the CPU | 12–15 ms | 25 Nov, `bbc5b1b` |
| GPU pipeline warmed up when a photo opens | first render 80 ms | 16 ms | 25 Nov, `8cd13ca` |
| Histogram and colour readout moved off the main thread; inspector sections redraw only when their own values change | drag median 16.5 ms, p95 54 ms | median 8.3 ms, p95 13–15 ms | 29 Nov, `906ff10` |
| Background analysis pauses while Develop renders, not only while the mouse is down | drag median 18.1 ms | 10.6–11.2 ms | 30 Nov, `37783bc` |
| Assist views kept out of slider updates | Assist added about 1.5 ms per drag tick | 0.3–1.4 ms | 2 Dec, `67280ca` |

### Earlier records (not re-measured)

| What | Value | Source |
|---|---|---|
| 1:1 zoom on a 24 MP raw | First view 124 ms; re-render after a slider change 13 ms; small pan 14 ms | commit `ce797ea` (2026-11-26) |
| Object mask (SAM 2.1 Small, Core ML on CPU+GPU) | About 5 s to encode once per photo, then about 0.4 s per click | commit `5c08ab0` (2026-11-30) |
| Vision analysis | 7 photos in under 2.5 s; burst grouping 1.2 s | commit `d543e38` (2026-11-30) |
| Library queries, 5,000 photos | 10–20 ms | commit `5a24155`, `docs/ROADMAP.md` M7 |

Configured, not measured: the preview cache is 1 GB with least-recently-used eviction (`crates/catalog/src/render.rs`).
