// The reel: about 87 s at 30 fps, no audio, from storyboard v2. Scene order and overlaps were planned with
// the choreograph skill: one main motion at a time (camera, cursor or the app itself), cuts on action,
// short crossfades, and each beat held long enough to read its caption.
import React from "react";
import { AbsoluteFill, Sequence, interpolate, useCurrentFrame, useVideoConfig } from "remotion";
import {
  C, Caption, CamKey, ChapterCard, ChapterTag, CreditsCard, Cursor, CursorKey, EASE_OUT, EvalsCodeCard, EvalsJudgeCard,
  OpenCard, Rect, Timeline, Window, useCamera, useTimeline,
} from "./parts";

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

// ---- Library → Develop (5 s) ----
const LibraryScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const hero: Rect = { x: 650, y: 110, w: 190, h: 160 }; // the Leica photo's cell: top row, fourth column
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 12, target: hero, zoom: square ? 1.6 : 1.3 }], width, height);
  const dev = useCamera([{ at: 0, zoom: 1 }], width, height);
  const t = interpolate(f, [S(3.2), S(3.2) + 6], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: EASE_OUT });
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <div style={{ opacity: 1 - t }}><Window scene="library" index={0} cam={cam}><Cursor keys={[{ at: 6, x: 900, y: 520 }, { at: 40, x: 745, y: 190 }, { at: 58, x: 745, y: 190, click: true }]} /></Window></div>
      <div style={{ opacity: t }}><Window scene="develop" index={0} cam={dev} /></div>
      <Caption from={8} to={S(6)} text="Rate, flag and filter your raws." square={square} />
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

// ---- AI Assist: a conversation (20 s) ----
const ThreadScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("thread");
  // When each captured step shows (frames into the scene); the nudge frames play out at the end.
  const beats: [string, number][] = [["idle", 0], ["thinking", 34], ["answer1", 62], ["asking2", 118], ["answer2", 146],
    ["asking3", 190], ["answer3", 218], ["pins", 270], ["hover", 300], ["open", 322], ["trying", 356], ["tried", 380],
    ["thumbs", 436], ["ghosts", 486], ["applied", 520]];
  const nudgeAt = 556, nudgeLen = 50;
  let label = "idle";
  for (const [l, at] of beats) if (f >= at) label = l;
  const nudges = (t?.frames ?? []).filter((x) => x.label === "nudge");
  let idx = t?.frames.find((x) => x.label === label)?.frame ?? 0;
  if (f >= nudgeAt && nudges.length) idx = nudges[Math.min(nudges.length - 1, Math.floor(((f - nudgeAt) / nudgeLen) * nudges.length))].frame;
  const at = (name: string, l: string) => t?.frames.find((x) => x.label === l)?.anchors[name];
  const panel: Rect = { x: 968, y: 70, w: 300, h: 720 };
  const photo = at("photo", "idle");
  const pz = square ? 1.75 : 1.45;
  const cam = useCamera([
    { at: 0, target: panel, zoom: pz },
    { at: 262, target: photo, zoom: square ? 1.3 : 1.12 },
    { at: 348, target: panel, zoom: pz },
    { at: 480, target: grow(at("apply", "ghosts"), 260), zoom: pz },
    { at: 540, target: grow(at("slider.shadows", "applied"), 220), zoom: pz },
  ], width, height);
  const c = (r?: Rect, dx = 0.5, dy = 0.5) => (r ? { x: r.x + r.w * dx, y: r.y + r.h * dy } : { x: 640, y: 400 });
  const comp = c(at("composer", "idle"), 0.3), pin1 = c(at("pin.1", "pins")), try1 = c(at("try.1", "open")),
    thumbs = c(at("thumbs", "tried"), 0.12), apply = c(at("apply", "ghosts"));
  const sl = at("slider.shadows", "applied");
  const thumbX = (v: number) => (sl ? sl.x + 6 + ((v + 100) / 200) * (sl.w - 12) : 1100);
  const slY = sl ? sl.y + sl.h - 12 : 400;
  const keys: CursorKey[] = [
    { at: 8, x: comp.x + 60, y: comp.y + 60 }, { at: 28, x: comp.x, y: comp.y, click: true },
    { at: 112, x: comp.x, y: comp.y, click: true }, { at: 184, x: comp.x, y: comp.y, click: true },
    { at: 272, x: pin1.x + 90, y: pin1.y + 70 }, { at: 296, x: pin1.x + 2, y: pin1.y + 2 }, { at: 318, x: pin1.x + 2, y: pin1.y + 2, click: true },
    { at: 344, x: try1.x, y: try1.y }, { at: 352, x: try1.x, y: try1.y, click: true },
    { at: 420, x: thumbs.x, y: thumbs.y }, { at: 432, x: thumbs.x, y: thumbs.y, click: true },
    { at: 500, x: apply.x, y: apply.y }, { at: 516, x: apply.x, y: apply.y, click: true },
    ...(nudges.length ? [{ at: nudgeAt - 12, x: thumbX(nudges[0].values.shadows), y: slY }, { at: nudgeAt - 2, x: thumbX(nudges[0].values.shadows), y: slY, click: true },
      ...nudges.map((x, n) => ({ at: nudgeAt + Math.round((n / nudges.length) * nudgeLen), x: thumbX(x.values.shadows), y: slY }))] : []),
  ];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="thread" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="AI Assist" square={square} />
      <Caption from={6} to={108} text="Ask for an edit in plain words." square={square} />
      <Caption from={114} to={262} text="Keep talking: each reply builds on the last." square={square} />
      <Caption from={268} to={428} text="It marks what's worth trying next, on the photo." square={square} />
      <Caption from={434} to={482} text="Thumbs up or down feed the evals." square={square} />
      <Caption from={488} to={540} text="Nothing changes until you Apply. Then it's all on the sliders…" square={square} />
      <Caption from={546} to={S(20)} text="…so you can fine-tune it by hand." square={square} />
    </AbsoluteFill>
  );
};

// ---- AI Assist: learns your style (5 s) ----
const StyleScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("style");
  const beats: [string, number][] = [["idle", 0], ["thinking", 40], ["style", 52], ["ghosts", 100], ["applied", 122]];
  let label = "idle";
  for (const [l, at] of beats) if (f >= at) label = l;
  const idx = t?.frames.find((x) => x.label === label)?.frame ?? 0;
  const chip = t?.frames[0]?.anchors["chip.style"];
  const panel: Rect = { x: 968, y: 70, w: 300, h: 720 };
  const cam = useCamera([{ at: 0, target: panel, zoom: square ? 1.6 : 1.3 }, { at: 96, zoom: 1 }], width, height);
  const cx = chip ? chip.x + chip.w / 2 : 1100, cy = chip ? chip.y + chip.h / 2 : 300;
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="style" index={idx} cam={cam}><Cursor keys={[{ at: 6, x: cx + 50, y: cy + 60 }, { at: 30, x: cx, y: cy }, { at: 38, x: cx, y: cy, click: true }, { at: 70, x: cx - 260, y: cy + 380 }]} /></Window>
      <ChapterTag text="AI Assist" square={square} />
      <Caption from={6} to={S(5)} text="Auto (my style) learns from your own edits, on your Mac." square={square} />
    </AbsoluteFill>
  );
};

// ---- Select part of a photo, then masks (11 s) ----
const SelectScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("select");
  const frames = t?.frames ?? [];
  const drags = frames.filter((x) => x.label === "drag"), splits = frames.filter((x) => x.label === "split");
  const pick = (l: string) => frames.find((x) => x.label === l)?.frame ?? 0;
  const dragAt = 14, dragLen = 22, splitAt = 150, splitLen = 70;
  let idx = pick("base");
  if (f >= dragAt && drags.length) idx = drags[Math.min(drags.length - 1, Math.floor(((f - dragAt) / dragLen) * drags.length))].frame;
  if (f >= dragAt + dragLen) idx = pick("box");
  if (f >= dragAt + dragLen + 10) idx = pick("snapped");
  if (f >= 108) idx = pick("thinking");
  if (f >= 124) idx = pick("answer");
  if (f >= splitAt && splits.length) idx = splits[Math.min(splits.length - 1, Math.floor(((f - splitAt) / splitLen) * splits.length))].frame;
  if (f >= splitAt + splitLen + 4) idx = pick("masksBase");
  if (f >= 250) idx = pick("subject");
  if (f >= 290) idx = pick("sky");
  const photo = frames[0]?.anchors.photo;
  const pr = photo ?? { x: 70, y: 85, w: 1055, h: 705 };
  const P = (x: number, y: number) => ({ x: pr.x + pr.w * x, y: pr.y + pr.h * y });
  const a = P(0.36, 0.69), b = P(0.66, 0.985);
  const chip = frames.find((x) => x.label === "snapped")?.anchors["sel.Make this the focus"];
  const ch = chip ? { x: chip.x + chip.w / 2, y: chip.y + chip.h / 2 } : { x: a.x + 120, y: a.y - 60 };
  const hx = (x: number) => pr.x + pr.w * x;
  const cam = useCamera([{ at: 0, target: photo, zoom: square ? 1.3 : 1.08 }, { at: 236, zoom: 1 }], width, height);
  const keys: CursorKey[] = [
    { at: 4, x: a.x - 40, y: a.y - 40 }, { at: dragAt - 2, x: a.x, y: a.y, click: true },
    ...drags.map((x, n) => ({ at: dragAt + Math.round(((n + 1) / drags.length) * dragLen), x: a.x + (b.x - a.x) * (x.values.t ?? 0), y: a.y + (b.y - a.y) * (x.values.t ?? 0) })),
    { at: 92, x: ch.x, y: ch.y }, { at: 104, x: ch.x, y: ch.y, click: true },
    ...splits.map((x, n) => ({ at: splitAt + Math.round((n / splits.length) * splitLen), x: hx(x.values.splitX ?? 0.5) + 4, y: pr.y + pr.h / 2 + 4 })),
  ];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="select" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <ChapterTag text="Masks and selection" square={square} />
      <Caption from={8} to={104} text="Drag over part of a photo: the selection snaps to the object." square={square} />
      <Caption from={110} to={236} text="Then ask about just that part." square={square} />
      <Caption from={242} to={S(11)} text="Subject and sky masks in one click, found on your Mac." square={square} />
    </AbsoluteFill>
  );
};

// ---- Culling: the lineup (6 s). The CC0 samples have no bursts or faces, so only what they show. ----
const CullingScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 8, zoom: square ? 1.1 : 1.04 }], width, height);
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="lineup" index={0} cam={cam}><Cursor keys={[{ at: 10, x: 900, y: 600 }, { at: 46, x: 330, y: 250 }, { at: 58, x: 330, y: 250, click: true }]} /></Window>
      <ChapterTag text="Culling" square={square} />
      <Caption from={8} to={S(6)} text="Line up similar shots side by side to pick the keeper." square={square} />
    </AbsoluteFill>
  );
};

const SCENES: [number, (square: boolean) => React.ReactNode][] = [
  [S(4), (sq) => <OpenCard square={sq} line="A raw photo editor for the Mac" />],
  [S(6), (sq) => <LibraryScene square={sq} />],
  [S(7), (sq) => <DevelopScene square={sq} />],
  [S(6), (sq) => <PresetsScene square={sq} />],
  [S(2), (sq) => <ChapterCard square={sq} title="AI Assist" line="Claude, asked in plain words. Every change is a slider you can see." />],
  [S(20), (sq) => <ThreadScene square={sq} />],
  [S(5), (sq) => <StyleScene square={sq} />],
  [S(11), (sq) => <SelectScene square={sq} />],
  [S(6), (sq) => <CullingScene square={sq} />],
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
