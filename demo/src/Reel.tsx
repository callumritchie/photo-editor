// The reel: 45 s at 30 fps, no audio. Scene order and overlaps were planned with the choreograph skill:
// one main motion at a time (camera, cursor or the app itself), cuts on action, short crossfades.
import React from "react";
import { AbsoluteFill, Sequence, interpolate, useCurrentFrame, useVideoConfig } from "remotion";
import {
  BrandCard, C, Caption, CamKey, Cursor, CursorKey, EASE_OUT, EvalsCard, Rect, Timeline, Window,
  useCamera, useTimeline,
} from "./parts";

export const FPS = 30;
const S = (s: number) => Math.round(s * FPS);
export const REEL_FRAMES = S(45);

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
  const t = interpolate(f, [S(2.2), S(2.2) + 6], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: EASE_OUT });
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <div style={{ opacity: 1 - t }}><Window scene="library" index={0} cam={cam}><Cursor keys={[{ at: 6, x: 900, y: 520 }, { at: 40, x: 745, y: 190 }, { at: 58, x: 745, y: 190, click: true }]} /></Window></div>
      <div style={{ opacity: t }}><Window scene="exposure" index={0} cam={dev} /></div>
      <Caption from={8} to={S(5)} text="Your library. Originals never touched." square={square} />
    </AbsoluteFill>
  );
};

// ---- Live editing (6 s) ----
const ExposureScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("exposure");
  const n = t?.frames.length ?? 1;
  const lead = 20, run = S(4) - lead - 8;
  const i = Math.max(0, Math.min(n - 1, Math.floor(((f - lead) / run) * n)));
  const slider = t?.frames[0]?.anchors["slider.exposure"];
  // The histogram (top of the inspector) down to the Exposure slider, so both move together on screen.
  const target = slider ? { x: slider.x - 330, y: slider.y - 400, w: slider.w + 360, h: 460 } : undefined;
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 10, target, zoom: square ? 1.6 : 1.35 }], width, height);
  const thumb = (k: number): CursorKey => {
    const v = t?.frames[k]?.values.exposure ?? 0;
    const r = slider ?? { x: 980, y: 400, w: 260, h: 40 };
    return { at: lead + Math.round((k / n) * run), x: r.x + 6 + ((v + 5) / 10) * (r.w - 12), y: r.y + r.h - 12 };
  };
  const keys: CursorKey[] = t ? [{ ...thumb(0), at: 8 }, { ...thumb(0), at: lead - 2, click: true }, ...Array.from({ length: n }, (_, k) => thumb(k))] : [];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="exposure" index={i} cam={cam}><Cursor keys={keys} /></Window>
      <Caption from={10} to={S(4)} text="Every slider updates live: about 5 ms per change on an M1 Air." square={square} />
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
      <Caption from={6} to={92} text="Presets preview as you hover." square={square} />
      <Caption from={98} to={S(6)} text="Compare before and after." square={square} />
    </AbsoluteFill>
  );
};

// ---- AI assist, the hero (14 s) ----
const AssistScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("assist");
  // Beats: when each captured step shows.
  const beats: [string, number][] = [["idle", 0], ["thinking", 40], ["answer", 75], ["pins", 115], ["hover", 160], ["open", 190], ["trying", 245], ["tried", 270], ["ghosts", 335], ["applied", 380]];
  let label = "idle";
  for (const [l, at] of beats) if (f >= at) label = l;
  const step = byLabel(t, label), idx = step?.frame ?? 0;
  const a = (name: string, l = "pins") => byLabel(t, l)?.anchors[name];
  const panel: Rect = { x: 968, y: 70, w: 300, h: 720 };
  const photo = a("photo", "idle");
  const pz = square ? 1.75 : 1.45;
  const cam = useCamera([
    { at: 0, target: panel, zoom: pz },
    { at: 112, target: photo, zoom: square ? 1.3 : 1.12 },
    { at: 236, target: grow(a("row.1"), 140), zoom: pz },
    { at: 268, target: grow(a("apply", "tried"), 220), zoom: pz },
    { at: 332, zoom: 1 },
  ], width, height);
  const comp = center(a("composer", "idle"), 0.3), pin1 = center(a("pin.1")), try1 = center(a("try.1")), apply = center(a("apply", "tried"));
  const keys: CursorKey[] = [
    { at: 6, x: comp.x + 60, y: comp.y + 60 }, { at: 26, x: comp.x, y: comp.y, click: true },
    { at: 120, x: pin1.x + 90, y: pin1.y + 70 }, { at: 156, x: pin1.x + 2, y: pin1.y + 2 }, { at: 186, x: pin1.x + 2, y: pin1.y + 2, click: true },
    { at: 226, x: try1.x, y: try1.y }, { at: 240, x: try1.x, y: try1.y, click: true },
    { at: 300, x: apply.x - 40, y: apply.y + 30 }, { at: 366, x: apply.x, y: apply.y }, { at: 376, x: apply.x, y: apply.y, click: true },
  ];
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <Window scene="assist" index={idx} cam={cam}><Cursor keys={keys} /></Window>
      <Caption from={8} to={112} text="Describe an edit. Get sliders, not pixels." square={square} />
      <Caption from={118} to={232} text="It also marks what's worth trying next." square={square} />
      <Caption from={240} to={330} text="Try one: it builds on the draft." square={square} />
      <Caption from={336} to={S(14)} text="Nothing changes until you Apply." square={square} />
    </AbsoluteFill>
  );
};

// ---- On your Mac (5 s) ----
const LocalScene: React.FC<Props> = ({ square }) => {
  const { width, height } = useVideoConfig();
  const f = useCurrentFrame();
  const t = useTimeline("mask");
  const photo = t?.frames[0]?.anchors.photo;
  const cam = useCamera([{ at: 0, zoom: 1 }, { at: 0, target: photo, zoom: square ? 1.3 : 1.1 }], width, height);
  const full = useCamera([{ at: 0, zoom: 1 }, { at: 75, zoom: square ? 1.08 : 1.03 }], width, height);
  const maskStep = f >= 30 ? 1 : 0;
  const lineup = interpolate(f, [72, 78], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      <div style={{ opacity: 1 - lineup }}><Window scene="mask" index={maskStep} cam={cam} /></div>
      <div style={{ opacity: lineup }}><Window scene="lineup" index={0} cam={full} /></div>
      <Caption from={6} to={72} text="Subject, sky and object masks in one click." square={square} />
      <Caption from={78} to={S(5)} text="Culling help on your Mac: free, private, offline." square={square} />
    </AbsoluteFill>
  );
};

// ---- The reel ----
export const Reel: React.FC<Props> = ({ square }) => {
  const scenes: [number, React.ReactNode][] = [
    [S(3), <BrandCard square={square} line="A darkroom for raw photos on the Mac" />],
    [S(5), <LibraryScene square={square} />],
    [S(4), <ExposureScene square={square} />],
    [S(6), <PresetsScene square={square} />],
    [S(14), <AssistScene square={square} />],
    [S(5), <LocalScene square={square} />],
    [S(5), <EvalsCard square={square} />],
    [S(3), <BrandCard square={square} url="github.com/callumritchie/photo-editor" />],
  ];
  let at = 0;
  return (
    <AbsoluteFill style={{ background: C.canvas }}>
      {scenes.map(([len, node], k) => {
        const from = at; at += len;
        return <Sequence key={k} from={from} durationInFrames={len}><Fade len={len}>{node}</Fade></Sequence>;
      })}
    </AbsoluteFill>
  );
};
