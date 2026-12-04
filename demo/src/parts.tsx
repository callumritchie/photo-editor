// Building blocks: the captured window (with a camera that springs between targets), a drawn cursor,
// captions and the brand cards. Motion rules (animate, apple-design): springs at damping 1 for the camera,
// strong ease-out for entrances, nothing decorative, one main motion at a time (choreograph).
import React, { useEffect, useState } from "react";
import {
  AbsoluteFill, Easing, Img, continueRender, delayRender, interpolate, spring, staticFile,
  useCurrentFrame, useVideoConfig,
} from "remotion";
import { loadFont } from "@remotion/google-fonts/Inter";

const { fontFamily } = loadFont("normal", { weights: ["400", "600", "700"], subsets: ["latin"] });
export const FONT = fontFamily;
export const C = { canvas: "#161618", text: "#ededef", muted: "#a8a8b0", accent: "#ff8a2b", edge: "#ffffff1c" };
export const EASE_OUT = Easing.bezier(0.23, 1, 0.32, 1);

export type Rect = { x: number; y: number; w: number; h: number };
export type TimelineFrame = { frame: number; label: string; values: Record<string, number>; anchors: Record<string, Rect> };
export type Timeline = { window: { w: number; h: number; scale: number }; frames: TimelineFrame[] };

/** A scene's timeline.json from scripts/capture-demo.sh (null for single-still scenes). */
export function useTimeline(scene: string): Timeline | null {
  const [t, setT] = useState<Timeline | null>(null);
  const [handle] = useState(() => delayRender(`timeline ${scene}`));
  useEffect(() => {
    fetch(staticFile(`frames/${scene}/timeline.json`))
      .then((r) => (r.ok ? r.json() : null))
      .then((j) => { setT(j); continueRender(handle); })
      .catch(() => continueRender(handle));
  }, [handle, scene]);
  return t;
}

export const WIN = { w: 1280, h: 800 }; // window points; frames are 2× pixels

/** Where the window sits in the frame with no camera move: centred, as large as fits with a margin. */
function baseFit(width: number, height: number) {
  const s = Math.min((width * 0.9) / WIN.w, (height * 0.86) / WIN.h);
  return { s, x: (width - WIN.w * s) / 2, y: (height - WIN.h * s) / 2 };
}

export type CamKey = { at: number; target?: Rect; zoom?: number };

/** Spring between camera keys. A key with a target and zoom centres that rectangle at that zoom. */
export function useCamera(keys: CamKey[], width: number, height: number) {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const base = baseFit(width, height);
  const pose = (k: CamKey) => {
    const z = k.zoom ?? 1;
    if (!k.target || z === 1) return { s: base.s, x: base.x, y: base.y };
    const s = base.s * z;
    const cx = k.target.x + k.target.w / 2, cy = k.target.y + k.target.h / 2;
    return { s, x: width / 2 - cx * s, y: height / 2 - cy * s };
  };
  let cur = pose(keys[0]);
  for (let i = 1; i < keys.length; i++) {
    if (frame < keys[i].at) break;
    const p = spring({ frame: frame - keys[i].at, fps, config: { damping: 200, stiffness: 60, mass: 1 } });
    const next = pose(keys[i]);
    cur = { s: cur.s + (next.s - cur.s) * p, x: cur.x + (next.x - cur.x) * p, y: cur.y + (next.y - cur.y) * p };
  }
  return cur;
}

/** The captured window: one PNG per step, shown by step index, drawn as a floating window. */
export const Window: React.FC<{ scene: string; index: number; cam: { s: number; x: number; y: number }; children?: React.ReactNode }> = ({ scene, index, cam, children }) => (
  <div style={{ position: "absolute", left: cam.x, top: cam.y, width: WIN.w, height: WIN.h, transform: `scale(${cam.s})`, transformOrigin: "0 0" }}>
    <div style={{ position: "absolute", inset: 0, borderRadius: 12, overflow: "hidden", boxShadow: "0 30px 80px #000000b0, 0 0 0 1px #ffffff1f" }}>
      <Img src={staticFile(`frames/${scene}/frame_${String(index).padStart(3, "0")}.png`)} style={{ width: WIN.w, height: WIN.h, display: "block" }} />
    </div>
    {children}
  </div>
);

export type CursorKey = { at: number; x: number; y: number; click?: boolean };

/** A macOS-style arrow, in window points, eased between keys; a click presses it briefly. */
export const Cursor: React.FC<{ keys: CursorKey[] }> = ({ keys }) => {
  const frame = useCurrentFrame();
  if (!keys.length || frame < keys[0].at) return null;
  let x = keys[0].x, y = keys[0].y, pressed = 1;
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i], prev = keys[i - 1];
    if (prev && frame >= prev.at && frame < k.at) {
      const t = interpolate(frame, [prev.at, k.at], [0, 1], { easing: Easing.bezier(0.45, 0, 0.2, 1) });
      x = prev.x + (k.x - prev.x) * t; y = prev.y + (k.y - prev.y) * t;
    } else if (frame >= k.at) { x = k.x; y = k.y; }
    if (k.click && frame >= k.at && frame < k.at + 8) pressed = interpolate(frame - k.at, [0, 3, 8], [1, 0.82, 1]);
  }
  const fade = interpolate(frame, [keys[0].at, keys[0].at + 6], [0, 1], { extrapolateRight: "clamp" });
  return (
    <svg width="24" height="34" viewBox="0 0 24 34" style={{ position: "absolute", left: x, top: y, opacity: fade, transform: `scale(${pressed})`, transformOrigin: "2px 2px", filter: "drop-shadow(0 2px 3px #0008)" }}>
      <path d="M2 2 L2 26 L8 20 L12.5 30 L16.5 28.2 L12 18.5 L20 18.5 Z" fill="#000" stroke="#fff" strokeWidth="1.6" strokeLinejoin="round" />
    </svg>
  );
};

/** A caption that rises 8 px and fades in (250 ms ease-out), and fades out before its end. */
export const Caption: React.FC<{ from: number; to: number; text: string; square: boolean }> = ({ from, to, text, square }) => {
  const frame = useCurrentFrame();
  if (frame < from || frame >= to) return null;
  const inT = interpolate(frame, [from, from + 8], [0, 1], { easing: EASE_OUT, extrapolateRight: "clamp" });
  const outT = interpolate(frame, [to - 6, to], [1, 0], { extrapolateLeft: "clamp" });
  return (
    <div style={{ position: "absolute", left: 0, right: 0, bottom: square ? 70 : 54, display: "flex", justifyContent: "center", opacity: inT * outT, transform: `translateY(${(1 - inT) * 8}px)` }}>
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 38 : 40, letterSpacing: -0.4, color: C.text, padding: "14px 26px", borderRadius: 14, background: "#161618e6", boxShadow: "0 0 0 1px #ffffff14", maxWidth: square ? 900 : 1500, textAlign: "center", lineHeight: 1.25 }}>
        {text}
      </div>
    </div>
  );
};

/** Title and end cards: the mark develops in (tone ramp, shadows to highlights), then the wordmark. */
export const BrandCard: React.FC<{ line?: string; url?: string; square: boolean }> = ({ line, url, square }) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const mark = spring({ frame, fps, config: { damping: 200 } });
  const word = interpolate(frame, [10, 24], [0, 1], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const sub = interpolate(frame, [22, 36], [0, 1], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <AbsoluteFill style={{ background: C.canvas, alignItems: "center", justifyContent: "center", flexDirection: "column", gap: 34 }}>
      <div style={{ display: "flex", alignItems: "center", gap: 28 }}>
        <Img src={staticFile("fixtone-mark.svg")} style={{ width: square ? 96 : 120, opacity: mark, transform: `scale(${0.92 + 0.08 * mark})` }} />
        <Img src={staticFile("fixtone-wordmark-on-dark.svg")} style={{ height: square ? 64 : 80, opacity: word, transform: `translateX(${(1 - word) * -10}px)` }} />
      </div>
      {line && <div style={{ fontFamily: FONT, fontSize: square ? 36 : 40, color: C.muted, opacity: sub, transform: `translateY(${(1 - sub) * 8}px)` }}>{line}</div>}
      {url && <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 34 : 38, color: C.accent, opacity: sub }}>{url}</div>}
    </AbsoluteFill>
  );
};

/** The evals card: three numbers count up, then the white-balance result. */
export const EvalsCard: React.FC<{ square: boolean }> = ({ square }) => {
  const frame = useCurrentFrame();
  const n = (to: number, start: number) => Math.round(interpolate(frame, [start, start + 18], [0, to], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" }));
  const show = (start: number) => interpolate(frame, [start, start + 8], [0, 1], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const stat = (big: React.ReactNode, small: string, start: number) => (
    <div style={{ opacity: show(start), transform: `translateY(${(1 - show(start)) * 8}px)`, display: "flex", flexDirection: "column", alignItems: "center", gap: 8 }}>
      <div style={{ fontFamily: FONT, fontWeight: 700, fontSize: square ? 92 : 110, color: C.text, fontVariantNumeric: "tabular-nums", letterSpacing: -2 }}>{big}</div>
      <div style={{ fontFamily: FONT, fontSize: square ? 26 : 30, color: C.muted }}>{small}</div>
    </div>
  );
  return (
    <AbsoluteFill style={{ background: C.canvas, alignItems: "center", justifyContent: "center", flexDirection: "column", gap: square ? 50 : 64 }}>
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 40 : 44, color: C.text, opacity: show(0) }}>Evals check the AI does what you asked</div>
      <div style={{ display: "flex", gap: square ? 60 : 120, flexWrap: "wrap", justifyContent: "center" }}>
        {stat(n(46, 6), "test cases", 6)}
        {stat("pass/fail", "code checks, no AI judge", 14)}
        {stat(`$0.${String(n(45, 22)).padStart(2, "0")}`, "per live run", 22)}
      </div>
      <div style={{ fontFamily: FONT, fontSize: square ? 30 : 34, color: C.text, opacity: show(52), textAlign: "center", padding: "0 40px" }}>
        Caught: white balance moving the wrong way. <span style={{ color: C.accent, fontWeight: 600 }}>4 of 12 wrong → 16 of 16 right.</span>
      </div>
    </AbsoluteFill>
  );
};
