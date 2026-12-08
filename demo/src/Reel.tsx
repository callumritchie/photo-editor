// The reel: about 87 s at 30 fps, no audio, from storyboard v2. Scene order and overlaps were planned with
// the choreograph skill: one main motion at a time (camera, cursor or the app itself), cuts on action,
// short crossfades, and each beat held long enough to read its caption.
import React from "react";
import { AbsoluteFill, Sequence, interpolate, useCurrentFrame, useVideoConfig } from "remotion";
import {
  C, Caption, CamKey, ChapterCard, ChapterTag, CreditsCard, Cursor, CursorKey, EASE_OUT, EvalsCodeCard, EvalsJudgeCard,
  OpenCard, Rect, Timeline, Window, useCamera, useTimeline,
} from "./parts";
import { DS_FRAMES, DesignSystemScene } from "./ds";
import { Img, staticFile } from "remotion";

export const FPS = 30;
const S = (s: number) => Math.round(s * FPS);


type Props = { square: boolean };

/** Fades a scene in and out over a few frames (crossfades at most 200 ms). */
const Fade: React.FC<{ len: number; children: React.ReactNode; inF?: number; outF?: number }> = ({ len, children, inF = 5, outF = 5 }) => {
  const f = useCurrentFrame();
  const o = Math.min(interpolate(f, [0, inF], [0, 1], { extrapolateRight: "clamp" }), interpolate(f, [len - outF, len], [1, 0], { extrapolateLeft: "clamp" }));
  return <AbsoluteFill style={{ opacity: o, background: C.canvas }}>{children}</AbsoluteFill>;
};

const byLabel = (t: Timeline | null, label: string) => t?.frames.find((f) => f.label === label);
const center = (r?: Rect, dx = 0.5, dy = 0.5) => (r ? { x: r.x + r.w * dx, y: r.y + r.h * dy } : { x: 640, y: 400 });
const grow = (r: Rect | undefined, pad: number): Rect | undefined => (r ? { x: r.x - pad, y: r.y - pad, w: r.w + pad * 2, h: r.h + pad * 2 } : undefined);

/** Plays a captured timeline as beats: each label (a run of frames that share it) gets `len` reel
 *  frames, in order, its frames spread evenly across them. Returns the frame to show and when each
 *  beat starts, so cursor, camera and captions can be keyed to the beats rather than to fixed times. */
function playBeats(t: Timeline | null, beats: [string, number][], f: number) {
  let at = 0, idx = 0;
  const starts: Record<string, number> = {};
  for (const [label, len] of beats) {
    starts[label] = at;
    const run = t?.frames.filter((x) => x.label === label) ?? [];
    if (run.length && f >= at) idx = run[Math.min(run.length - 1, Math.floor(((f - at) / len) * run.length))].frame;
    at += len;
  }
  return { idx, starts, total: at };
}

// ---- Library: rate, flag and label a photo, then filter by rating and flag; into Develop (8 s) ----
const LIBRARY_BEATS: [string, number][] = [["base", 36], ["rate", 16], ["picked", 26], ["labelled", 40], ["minRating", 32], ["pickedOnly", 54]];
const LibraryScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("library");
  const { idx, starts: b } = playBeats(t, LIBRARY_BEATS, f);
  const a0 = t?.frames[0]?.anchors ?? {};
  const foot = a0["cellfoot.Canon-EOS_R6.cr3"];
  const cell: Rect | undefined = foot ? { x: foot.x, y: foot.y - foot.w * 0.8, w: foot.w, h: foot.w * 0.8 + foot.h } : undefined;
  const star4 = a0["filter.star.4"], pickedChip = a0["filter.Picked"];
  // The filter bar's left half (rating and flag) and the first row of the grid, which the filters narrow to.
  const bar: Rect | undefined = star4 && pickedChip ? { x: 0, y: star4.y - 30, w: pickedChip.x + pickedChip.w + 220, h: 330 } : undefined;
  const cam = useCamera([
    { at: 0, zoom: 1 },
    { at: 14, target: grow(cell, 60), zoom: square ? 2.2 : 1.9 },
    { at: b.labelled + 26, target: bar, zoom: square ? 1.5 : 1.6 },
  ], width, height);
  const c = (r?: Rect, dx = 0.5, dy = 0.5) => (r ? { x: r.x + r.w * dx, y: r.y + r.h * dy } : { x: 640, y: 400 });
  const stars = c(foot, 0.86), flag = c(cell, 0.06, 0.08), dot = c(foot, 0.03), s4 = c(star4), pk = c(pickedChip);
  const keys: CursorKey[] = [
    { at: 8, x: stars.x + 80, y: stars.y + 90 }, { at: b.rate - 6, x: stars.x, y: stars.y }, { at: b.rate - 2, x: stars.x, y: stars.y, click: true },
    { at: b.picked - 10, x: flag.x, y: flag.y }, { at: b.picked - 2, x: flag.x, y: flag.y, click: true },
    { at: b.labelled - 12, x: dot.x, y: dot.y }, { at: b.labelled - 2, x: dot.x, y: dot.y, click: true },
    { at: b.minRating - 12, x: s4.x, y: s4.y }, { at: b.minRating - 2, x: s4.x, y: s4.y, click: true },
    { at: b.pickedOnly - 12, x: pk.x, y: pk.y }, { at: b.pickedOnly - 2, x: pk.x, y: pk.y, click: true },
  ];
  const dev = useCamera([{ at: 0, zoom: 1 }], width, height);
  const out = interpolate(f, [S(8) - 34, S(8) - 28], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: EASE_OUT });
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <div style={{ opacity: 1 - out }}><Window scene="library" index={idx} cam={cam}><Cursor keys={keys} /></Window></div>
      <div style={{ opacity: out }}><Window scene="develop" index={0} cam={dev} /></div>
      <Caption from={8} to={b.labelled + 24} text="Rate, flag and label as you go." square={square} />
      <Caption from={b.labelled + 30} to={S(8) - 34} text="Then filter by any of them in one click." square={square} />
      <ChapterTag text="Library" square={square} />
    </AbsoluteFill>
  );
};

// ---- Develop: two drags, the render time on screen (7 s) ----
const DevelopScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("develop");
  const frames = t?.frames ?? [];
  const exp = frames.filter((x) => x.label === "exposure"), sh = frames.filter((x) => x.label === "shadows");
  const lead = 18, half = Math.round((S(7) - lead - 20) / 2);
  // Exposure over the first half, Shadows over the second.
  const k = f < lead ? 0 : f < lead + half ? Math.min(exp.length - 1, Math.floor(((f - lead) / half) * exp.length))
    : exp.length + Math.min(sh.length - 1, Math.floor(((f - lead - half) / half) * sh.length));
  const i = Math.max(0, Math.min(frames.length - 1, k));
  const a = frames[0]?.anchors ?? {};
  const sE = a["slider.exposure"], sS = a["slider.shadows"], ms = a.renderMs;
  const both = sE && ms ? { x: Math.min(sE.x, ms.x) - 40, y: sE.y - 60, w: sE.x + sE.w - Math.min(sE.x, ms.x) + 80, h: ms.y + ms.h - sE.y + 120 } : undefined;
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 8, target: sE ? { x: sE.x - 300, y: sE.y - 340, w: sE.w + 330, h: 420 } : undefined, zoom: square ? 1.6 : 1.35 },
    { at: lead + half - 10, target: sS ? { x: sS.x - 300, y: sS.y - 200, w: sS.w + 330, h: 320 } : undefined, zoom: square ? 1.6 : 1.35 },
    { at: S(7) - 70, target: both, zoom: square ? 1.0 : 1.0 }], width, height);
  const thumb = (key: string, r: Rect | undefined, lo: number, hi: number) => (x: (typeof frames)[number], at: number): CursorKey => {
    const v = x.values[key] ?? 0, rr = r ?? { x: 980, y: 400, w: 260, h: 40 };
    return { at, x: rr.x + 6 + ((v - lo) / (hi - lo)) * (rr.w - 12), y: rr.y + rr.h - 12 };
  };
  const tE = thumb("exposure", sE, -5, 5), tS = thumb("shadows", sS, -100, 100);
  const keys: CursorKey[] = t && exp.length && sh.length ? [
    { ...tE(exp[0], 6) }, { ...tE(exp[0], lead - 2), click: true },
    ...exp.map((x, n) => tE(x, lead + Math.round((n / exp.length) * half))),
    { ...tS(sh[0], lead + half - 4), click: true },
    ...sh.map((x, n) => tS(x, lead + half + Math.round((n / sh.length) * half))),
  ] : [];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="develop" index={i} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="Develop" square={square} />
      <Caption from={10} to={lead + half} text="A raw engine written in Rust, running on the GPU…" square={square} />
      <Caption from={lead + half + 4} to={S(7)} text="…in a native Swift app. Each change renders in milliseconds." square={square} />
    </AbsoluteFill>
  );
};

// ---- Presets: hover previews, then before / after (6 s) ----
const PresetsScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("presets");
  const n = t?.frames.length ?? 1;
  const splitStart = 4, splitLead = 100, splitRun = S(6) - splitLead - 6;
  let idx = 0;
  if (f >= 22) idx = 1;            // hover the first preset
  if (f >= 52) idx = 2;            // hover the second
  if (f >= 84) idx = 3;            // applied
  if (f >= splitLead) idx = Math.max(splitStart, Math.min(n - 1, splitStart + Math.floor(((f - splitLead) / splitRun) * (n - splitStart))));
  const a = t?.frames[1]?.anchors ?? {};
  const rowA = a["preset.Autumn Forest - A1"], rowB = a["preset.Autumn Forest - A4"];
  const photo = a.photo;
  const both: Rect | undefined = photo && rowA ? { x: photo.x, y: photo.y, w: rowA.x + rowA.w - photo.x, h: photo.h } : undefined;
  const cam = useCamera([
    { at: 0, target: both, zoom: square ? 1.15 : 1.02 },
    { at: 92, target: photo, zoom: square ? 1.35 : 1.12 },
  ], width, height);
  const pa = rowA ? { x: rowA.x + 70, y: rowA.y + 8 } : { x: 1060, y: 450 };
  const pb = rowB ? { x: rowB.x + 70, y: rowB.y + 8 } : { x: 1060, y: 510 };
  const handle = (k: number): CursorKey => {
    const r = photo ?? { x: 70, y: 85, w: 1055, h: 705 };
    const x = t?.frames[k]?.values.splitX ?? 0.5;
    return { at: splitLead + Math.round(((k - splitStart) / (n - splitStart)) * splitRun), x: r.x + r.w * x + 4, y: r.y + r.h / 2 + 4 };
  };
  const keys: CursorKey[] = t ? [
    { at: 4, x: pa.x + 60, y: pa.y + 90 }, { at: 20, x: pa.x, y: pa.y },
    { at: 50, x: pb.x, y: pb.y }, { at: 82, x: pb.x, y: pb.y, click: true },
    { ...handle(splitStart), at: 96 }, ...Array.from({ length: n - splitStart }, (_, k) => handle(k + splitStart)),
  ] : [];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="presets" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="Develop" square={square} />
      <Caption from={6} to={92} text="Presets preview as you hover." square={square} />
      <Caption from={98} to={S(6)} text="Compare before and after." square={square} />
    </AbsoluteFill>
  );
};

// ---- AI Assist: a conversation, typed, with the agent thinking (32 s) ----
const THREAD_BEATS: [string, number][] = [["idle", 30], ["type1", 40], ["thinking", 36], ["answer1", 90], ["type2", 30], ["asking2", 36],
  ["answer2", 80], ["type3", 28], ["asking3", 36], ["answer3", 80], ["pins", 40], ["hover", 30], ["open", 50], ["trying", 30],
  ["tried", 80], ["thumbs", 70], ["ghosts", 40], ["applied", 40], ["nudge", 50]];
const ThreadScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("thread");
  const { idx, starts: b } = playBeats(t, THREAD_BEATS, f);
  const nudges = (t?.frames ?? []).filter((x) => x.label === "nudge");
  const at = (name: string, l: string) => t?.frames.find((x) => x.label === l)?.anchors[name];
  const panel: Rect = { x: 968, y: 70, w: 300, h: 720 };
  const photo = at("photo", "idle");
  const pz = square ? 1.75 : 1.45;
  const cam = useCamera([
    { at: 0, target: panel, zoom: pz },
    { at: b.pins - 8, target: photo, zoom: square ? 1.3 : 1.12 },
    { at: b.trying - 8, target: panel, zoom: pz },
    { at: b.ghosts - 6, target: grow(at("apply", "ghosts"), 260), zoom: pz },
    { at: b.applied + 24, target: grow(at("slider.shadows", "applied"), 220), zoom: pz },
  ], width, height);
  const c = (r?: Rect, dx = 0.5, dy = 0.5) => (r ? { x: r.x + r.w * dx, y: r.y + r.h * dy } : { x: 640, y: 400 });
  const comp = c(at("composer", "idle"), 0.3), pin1 = c(at("pin.1", "pins")), try1 = c(at("try.1", "open")),
    thumbs = c(at("thumbs", "tried"), 0.12), apply = c(at("apply", "ghosts"));
  const sl = at("slider.shadows", "applied");
  const thumbX = (v: number) => (sl ? sl.x + 6 + ((v + 100) / 200) * (sl.w - 12) : 1100);
  const slY = sl ? sl.y + sl.h - 12 : 400;
  const nudgeLen = 50;
  const keys: CursorKey[] = [
    { at: 8, x: comp.x + 60, y: comp.y + 60 }, { at: b.type1 - 4, x: comp.x, y: comp.y, click: true },
    { at: b.type2 - 4, x: comp.x, y: comp.y, click: true }, { at: b.type3 - 4, x: comp.x, y: comp.y, click: true },
    { at: b.pins + 4, x: pin1.x + 90, y: pin1.y + 70 }, { at: b.hover - 4, x: pin1.x + 2, y: pin1.y + 2 }, { at: b.open - 4, x: pin1.x + 2, y: pin1.y + 2, click: true },
    { at: b.trying - 16, x: try1.x, y: try1.y }, { at: b.trying - 6, x: try1.x, y: try1.y, click: true },
    { at: b.thumbs - 18, x: thumbs.x, y: thumbs.y }, { at: b.thumbs - 4, x: thumbs.x, y: thumbs.y, click: true },
    { at: b.applied - 16, x: apply.x, y: apply.y }, { at: b.applied - 4, x: apply.x, y: apply.y, click: true },
    ...(nudges.length ? [{ at: b.nudge - 12, x: thumbX(nudges[0].values.shadows), y: slY }, { at: b.nudge - 2, x: thumbX(nudges[0].values.shadows), y: slY, click: true },
      ...nudges.map((x, n) => ({ at: b.nudge + Math.round((n / nudges.length) * nudgeLen), x: thumbX(x.values.shadows), y: slY }))] : []),
  ];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="thread" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="AI Assist" square={square} />
      <Caption from={6} to={b.type2 - 6} text="Ask for an edit in plain words." square={square} />
      <Caption from={b.type2} to={b.pins - 8} text="Keep talking: each reply builds on the last." square={square} />
      <Caption from={b.pins - 2} to={b.thumbs - 6} text="It marks what's worth trying next, on the photo." square={square} />
      <Caption from={b.thumbs} to={b.ghosts - 4} text="Thumbs up or down feed the evals." square={square} />
      <Caption from={b.ghosts + 2} to={b.nudge - 6} text="Nothing changes until you Apply. Then it's all on the sliders…" square={square} />
      <Caption from={b.nudge} to={S(32)} text="…so you can fine-tune it by hand." square={square} />
    </AbsoluteFill>
  );
};

// ---- AI Assist: learns your style, before and after (6 s) ----
const STYLE_BEATS: [string, number][] = [["idle", 32], ["thinking", 14], ["style", 26], ["split", 78], ["ghosts", 14], ["applied", 16]];
const StyleScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("style");
  const { idx, starts: b } = playBeats(t, STYLE_BEATS, f);
  const a0 = t?.frames[0]?.anchors ?? {};
  const chip = a0["chip.style"], photo = a0.photo;
  const panel: Rect = { x: 968, y: 70, w: 300, h: 720 };
  const cam = useCamera([{ at: 0, target: panel, zoom: square ? 1.6 : 1.3 }, { at: b.split - 10, target: photo, zoom: square ? 1.3 : 1.1 }, { at: b.ghosts, zoom: 1 }], width, height);
  const cx = chip ? chip.x + chip.w / 2 : 1100, cy = chip ? chip.y + chip.h / 2 : 300;
  const splits = (t?.frames ?? []).filter((x) => x.label === "split");
  const pr = photo ?? { x: 70, y: 85, w: 1055, h: 705 };
  const keys: CursorKey[] = [{ at: 6, x: cx + 50, y: cy + 60 }, { at: b.thinking - 6, x: cx, y: cy }, { at: b.thinking - 2, x: cx, y: cy, click: true },
    ...splits.map((x, n) => ({ at: b.split + Math.round((n / splits.length) * 78), x: pr.x + pr.w * (x.values.splitX ?? 0.5) + 4, y: pr.y + pr.h / 2 + 4 }))];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="style" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="AI Assist" square={square} />
      <Caption from={6} to={S(6)} text="Auto (my style) learns your look from photos you've edited, then applies it to new ones." square={square} />
    </AbsoluteFill>
  );
};

// ---- Select part of a photo, ask about it, narrow it, type about it, then masks (18 s) ----
const SelectScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("select");
  const frames = t?.frames ?? [];
  const drags = frames.filter((x) => x.label === "drag"), splits = frames.filter((x) => x.label === "split");
  const pick = (l: string) => frames.find((x) => x.label === l)?.frame ?? 0;
  const dragAt = 14, dragLen = 22, splitAt = 150, splitLen = 70;
  // After the split: the part / detail example from 240, then masks from 400.
  const steps: [number, string][] = [[240, "whole"], [266, "part"], [300, "detail"], [330, "partAgain"], [350, "toPanel"], [384, "typed"], [410, "partAnswer"],
    [450, "masksBase"], [472, "subject"], [504, "sky"]];
  const typing = frames.filter((x) => x.label === "type"), typeAt = 358, typeLen = 24;
  let idx = pick("base");
  if (f >= dragAt && drags.length) idx = drags[Math.min(drags.length - 1, Math.floor(((f - dragAt) / dragLen) * drags.length))].frame;
  if (f >= dragAt + dragLen) idx = pick("box");
  if (f >= dragAt + dragLen + 10) idx = pick("snapped");
  if (f >= 108) idx = pick("thinking");
  if (f >= 124) idx = pick("answer");
  if (f >= splitAt && splits.length) idx = splits[Math.min(splits.length - 1, Math.floor(((f - splitAt) / splitLen) * splits.length))].frame;
  for (const [at, l] of steps) if (f >= at && frames.some((x) => x.label === l)) idx = pick(l);
  if (f >= typeAt && f < 384 && typing.length) idx = typing[Math.min(typing.length - 1, Math.floor(((f - typeAt) / typeLen) * typing.length))].frame;
  const photo = frames[0]?.anchors.photo;
  const pr = photo ?? { x: 70, y: 85, w: 1055, h: 705 };
  const P = (x: number, y: number) => ({ x: pr.x + pr.w * x, y: pr.y + pr.h * y });
  const v0 = frames[0]?.values ?? {};
  const a = P(v0.ax ?? 0.36, v0.ay ?? 0.69), b = P(v0.bx ?? 0.66, v0.by ?? 0.985);
  const chip = frames.find((x) => x.label === "snapped")?.anchors["sel.Make this the focus"];
  // The portrait narrows with the named parts (Face, Eyes, Lips); other photos with Whole / Part / Detail.
  const people = !!frames.find((x) => x.label === "part")?.values.people;
  // Each chip as it sits in the popover just before its click.
  const partChip = (n: string, before: string) => {
    const r = frames.find((x) => x.label === before)?.anchors[`sel.${n}`];
    return r ? { x: r.x + r.w / 2, y: r.y + r.h / 2 } : null;
  };
  const narrow = people ? [partChip("Face", "whole"), partChip("Eyes", "part"), partChip("Lips", "detail")] : [];
  const ch = chip ? { x: chip.x + chip.w / 2, y: chip.y + chip.h / 2 } : { x: a.x + 120, y: a.y - 60 };
  const hx = (x: number) => pr.x + pr.w * x;
  const cam = useCamera([{ at: 0, target: photo, zoom: square ? 1.3 : 1.08 }, { at: 446, zoom: 1 }], width, height);
  const keys: CursorKey[] = [
    { at: 4, x: a.x - 40, y: a.y - 40 }, { at: dragAt - 2, x: a.x, y: a.y, click: true },
    ...drags.map((x, n) => ({ at: dragAt + Math.round(((n + 1) / drags.length) * dragLen), x: a.x + (b.x - a.x) * (x.values.t ?? 0), y: a.y + (b.y - a.y) * (x.values.t ?? 0) })),
    { at: 92, x: ch.x, y: ch.y }, { at: 104, x: ch.x, y: ch.y, click: true },
    ...splits.map((x, n) => ({ at: splitAt + Math.round((n / splits.length) * splitLen), x: hx(x.values.splitX ?? 0.5) + 4, y: pr.y + pr.h / 2 + 4 })),
    ...narrow.flatMap((p, n) => (p ? [{ at: [256, 290, 320][n], x: p.x, y: p.y }, { at: [264, 298, 328][n], x: p.x, y: p.y, click: true }] : [])),
  ];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="select" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="Masks and selection" square={square} />
      <Caption from={8} to={104} text="Drag over part of a photo: the selection snaps to the object." square={square} />
      <Caption from={110} to={236} text="Then ask about just that part." square={square} />
      <Caption from={242} to={346} text={people ? "Narrow it to the face, the eyes or the lips…" : "Narrow it to a part, or a detail…"} square={square} />
      <Caption from={350} to={444} text="…and type what you want." square={square} />
      <Caption from={450} to={S(18)} text="Subject and sky masks in one click, from on-device models." square={square} />
    </AbsoluteFill>
  );
};

/** A single captured still (a window of any size, or a sheet), centred and eased in. */
const Still: React.FC<{ scene: string; zoom?: number }> = ({ scene, zoom = 1 }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const z = zoom * (0.98 + 0.02 * interpolate(f, [0, 30], [0, 1], { extrapolateRight: "clamp", easing: EASE_OUT }));
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center" }}>
      <Img src={staticFile(`frames/${scene}/frame_000.png`)} style={{ maxWidth: width * 0.9, maxHeight: height * 0.8, transform: `scale(${z})`, borderRadius: 12, boxShadow: "0 30px 80px #000000b0, 0 0 0 1px #ffffff1f" }} />
    </AbsoluteFill>
  );
};

/** The whole session, then a click on the Soft focus filter narrows the grid (culling, from frame 124). */
const SoftFocus: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("softfocus");
  const click = 168;
  const idx = f >= click + 2 ? t?.frames.find((x) => x.label === "filtered")?.frame ?? 0 : 0;
  const chip = t?.frames[0]?.anchors["filter.Soft focus"];
  const area: Rect | undefined = chip ? { x: 0, y: chip.y - 30, w: chip.x + chip.w + 60, h: 330 } : undefined;
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 128, target: area, zoom: square ? 1.4 : 1.45 }], width, height);
  const c = chip ? { x: chip.x + chip.w / 2, y: chip.y + chip.h / 2 } : { x: 900, y: 130 };
  return <Window scene="softfocus" index={idx} cam={cam}><Cursor keys={[{ at: 132, x: c.x + 70, y: c.y + 120 }, { at: click - 4, x: c.x, y: c.y }, { at: click, x: c.x, y: c.y, click: true }]} /></Window>;
};

// ---- Culling: similar shots, the soft-focus filter, the lineup (12 s) ----
const CullingScene: React.FC<Props> = ({ square }) => {
  const f = useCurrentFrame();
  const a = interpolate(f, [124, 132], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: EASE_OUT });
  const b = interpolate(f, [236, 244], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: EASE_OUT });
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <AbsoluteFill style={{ opacity: 1 - a }}><Still scene="similar" zoom={square ? 1.3 : 1.6} /></AbsoluteFill>
      <AbsoluteFill style={{ opacity: a * (1 - b) }}><SoftFocus square={square} /></AbsoluteFill>
      <AbsoluteFill style={{ opacity: b }}><Still scene="lineup" /></AbsoluteFill>
      <ChapterTag text="Culling" square={square} />
      <Caption from={8} to={124} text="Find Similar Shots groups a session and marks the best of each group." square={square} />
      <Caption from={130} to={236} text="Filter to soft focus, closed eyes or the best picks in one click." square={square} />
      <Caption from={242} to={S(12)} text="Compare side by side. Apple's Vision framework does the analysis, on the Mac." square={square} />
    </AbsoluteFill>
  );
};

// ---- Settings: bring your own key, choose the model (5 s) ----
const SettingsScene: React.FC<Props> = ({ square }) => (
  <AbsoluteFill style={{ background: C.canvas }}>
    <Still scene="settings" zoom={square ? 1.5 : 1.75} />
    <ChapterTag text="AI Assist" square={square} />
    <Caption from={6} to={S(5)} text="Your own Claude API key, kept in the Keychain. Pick the model, see the cost." square={square} />
  </AbsoluteFill>
);

// ---- Design system (10 s): foundations, then components and their states ----
const DesignScene: React.FC<Props> = ({ square }) => (
  <AbsoluteFill style={{ background: C.canvas }}>
    <DesignSystemScene square={square} />
    <ChapterTag text="How it's built" square={square} />
    <Caption from={10} to={DS_FRAMES} text="One design system: every token, component and state the app uses." square={square} />
  </AbsoluteFill>
);

const SCENES: [number, (square: boolean) => React.ReactNode][] = [
  [S(4), (sq) => <OpenCard square={sq} line="An experimental raw photo editor for the Mac" />],
  [S(8), (sq) => <LibraryScene square={sq} />],
  [S(12), (sq) => <CullingScene square={sq} />],
  [S(7), (sq) => <DevelopScene square={sq} />],
  [S(6), (sq) => <PresetsScene square={sq} />],
  [S(2), (sq) => <ChapterCard square={sq} title="AI Assist" line="The Fixtone agent, asked in plain words. Every change is a slider you can see." />],
  [S(5), (sq) => <SettingsScene square={sq} />],
  [S(32), (sq) => <ThreadScene square={sq} />],
  [S(6), (sq) => <StyleScene square={sq} />],
  [S(18), (sq) => <SelectScene square={sq} />],
  [DS_FRAMES, (sq) => <DesignScene square={sq} />],
  [S(2), (sq) => <ChapterCard square={sq} title="Evals" line="How I check what the Fixtone agent answers: code checks first, then judges checked against my own labels." />],
  [S(7), (sq) => <EvalsCodeCard square={sq} />],
  [S(8), (sq) => <EvalsJudgeCard square={sq} />],
  [S(6), (sq) => <CreditsCard square={sq} />],
];
export const REEL_FRAMES = SCENES.reduce((n, [len]) => n + len, 0);

export const Reel: React.FC<Props> = ({ square }) => {
  let at = 0;
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      {SCENES.map(([len, node], k) => {
        const from = at; at += len;
        return <Sequence key={k} from={from} durationInFrames={len}><Fade len={len}>{node(square)}</Fade></Sequence>;
      })}
    </AbsoluteFill>
  );
};
