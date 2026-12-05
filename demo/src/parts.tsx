// Building blocks: the captured window (with a camera that springs between targets), a drawn cursor,
// captions and the brand cards. Motion rules (animate, apple-design): springs at damping 1 for the camera,
// strong ease-out for entrances, nothing decorative, one main motion at a time (choreograph).
import React, { useEffect, useState } from "react";
import {
  AbsoluteFill, Easing, Img, continueRender, delayRender, interpolate, spring, staticFile,
  useCurrentFrame, useVideoConfig,
} from "remotion";
// The app's own faces (design system: SF Pro Display at 20 px and up, SF Mono for numbers). The render
// runs in Chrome on a Mac, where these resolve to the system fonts.
export const FONT = '"SF Pro Display", -apple-system, BlinkMacSystemFont, system-ui, sans-serif';
export const MONO = '"SF Mono", ui-monospace, Menlo, monospace';
export const C = { canvas: "#161618", text: "#ededef", muted: "#a8a8b0", faint: "#74747c", accent: "#ff8a2b", edge: "#ffffff1c",
  panel: "#1f1f22", toneShadow: "#3a3a40", toneMid: "#8e8e96", toneLight: "#c4c4ca", pass: "#3fb27f" };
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
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 36 : 38, letterSpacing: "-0.012em", color: C.text, padding: "14px 26px", borderRadius: 14, background: "#161618e6", boxShadow: "0 0 0 1px #ffffff14", maxWidth: square ? 920 : 1500, textAlign: "center", lineHeight: 1.25, textWrap: "balance" } as React.CSSProperties}>
        {text}
      </div>
    </div>
  );
};

/** The safelight mark, drawn so it can develop in once: the amber light comes up, then the tone ramp
 *  appears from shadow to highlight (the brand's one animation for the mark). */
export const Mark: React.FC<{ size: number; start?: number }> = ({ size, start = 0 }) => {
  const f = useCurrentFrame() - start;
  const k = (a: number, b: number) => interpolate(f, [a, b], [0, 1], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const lit = k(0, 14), bars = [k(12, 24), k(16, 28), k(20, 32)];
  return (
    <svg width={size} height={size} viewBox="0 0 64 64">
      <defs><clipPath id="mark-disc"><circle cx="32" cy="32" r="27" /></clipPath></defs>
      <g clipPath="url(#mark-disc)">
        <rect x="0" y="0" width="64" height="64" fill="#1b1b1e" />
        <rect x="0" y="0" width="64" height="28.5" fill={C.accent} opacity={lit} />
        <rect x="0" y="32" width="22" height="32" fill={C.toneShadow} opacity={bars[0]} />
        <rect x="24" y="32" width="16" height="32" fill={C.toneMid} opacity={bars[1]} />
        <rect x="42" y="32" width="22" height="32" fill={C.toneLight} opacity={bars[2]} />
      </g>
    </svg>
  );
};

const rise = (frame: number, start: number, len = 10) =>
  interpolate(frame, [start, start + len], [0, 1], { easing: EASE_OUT, extrapolateLeft: "clamp", extrapolateRight: "clamp" });

/** The opening: the name, with the mark as its "o", then one line. */
export const OpenCard: React.FC<{ line: string; square: boolean }> = ({ line, square }) => {
  const f = useCurrentFrame();
  const size = square ? 150 : 190;
  const w = rise(f, 20, 12), s = rise(f, 40, 12);
  const letters: React.CSSProperties = { fontFamily: FONT, fontWeight: 700, fontSize: size, letterSpacing: "-0.01em", color: C.text, lineHeight: 1 };
  return (
    <AbsoluteFill style={{ background: C.canvas, alignItems: "center", justifyContent: "center", flexDirection: "column", gap: square ? 40 : 48 }}>
      <div style={{ display: "flex", alignItems: "center", gap: size * 0.02 }}>
        <span style={{ ...letters, opacity: w, transform: `translateX(${(1 - w) * 12}px)` }}>Fixt</span>
        <div style={{ marginTop: size * 0.2 }}><Mark size={size * 0.72} start={2} /></div>
        <span style={{ ...letters, opacity: w, transform: `translateX(${(1 - w) * -12}px)` }}>ne</span>
      </div>
      <div style={{ fontFamily: FONT, fontWeight: 500, fontSize: square ? 38 : 44, letterSpacing: "-0.015em", color: C.muted, opacity: s, transform: `translateY(${(1 - s) * 8}px)` }}>{line}</div>
    </AbsoluteFill>
  );
};

/** A chapter title between parts of the reel. */
export const ChapterCard: React.FC<{ title: string; line: string; square: boolean }> = ({ title, line, square }) => {
  const f = useCurrentFrame();
  const a = rise(f, 2), b = rise(f, 10);
  return (
    <AbsoluteFill style={{ background: C.canvas, alignItems: "center", justifyContent: "center", flexDirection: "column", gap: 18 }}>
      <div style={{ fontFamily: FONT, fontWeight: 700, fontSize: square ? 84 : 96, letterSpacing: "-0.03em", color: C.text, opacity: a, transform: `translateY(${(1 - a) * 10}px)` }}>{title}</div>
      <div style={{ fontFamily: FONT, fontWeight: 500, fontSize: square ? 34 : 38, letterSpacing: "-0.01em", color: C.muted, opacity: b, textAlign: "center", padding: "0 60px" }}>{line}</div>
    </AbsoluteFill>
  );
};

/** The chapter's name, small, top left, while its scenes play. */
export const ChapterTag: React.FC<{ text: string; square: boolean }> = ({ text, square }) => {
  const o = rise(useCurrentFrame(), 4);
  return (
    <div style={{ position: "absolute", left: square ? 40 : 48, top: square ? 36 : 36, display: "flex", alignItems: "center", gap: 12, opacity: o,
      padding: "10px 18px 10px 14px", borderRadius: 999, background: "#161618e6", boxShadow: "0 0 0 1px #ffffff14" }}>
      <svg width="22" height="22" viewBox="0 0 64 64"><defs><clipPath id="tag-disc"><circle cx="32" cy="32" r="27" /></clipPath></defs>
        <g clipPath="url(#tag-disc)"><rect width="64" height="28.5" fill={C.accent} /><rect y="32" width="22" height="32" fill={C.toneShadow} /><rect x="24" y="32" width="16" height="32" fill={C.toneMid} /><rect x="42" y="32" width="22" height="32" fill={C.toneLight} /></g></svg>
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 26 : 28, letterSpacing: "-0.01em", color: C.text }}>{text}</div>
    </div>
  );
};

const Row: React.FC<{ show: number; children: React.ReactNode; style?: React.CSSProperties }> = ({ show, children, style }) => (
  <div style={{ opacity: show, transform: `translateY(${(1 - show) * 8}px)`, ...style }}>{children}</div>
);

/** Evals, part 1: deterministic code checks, and what they caught. */
export const EvalsCodeCard: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const fs = square ? 0.86 : 1;
  const checks = ["sliders moved the right way", "untouched sliders stayed put", "a “centred” crop is centred", "quoted numbers match the photo"];
  return (
    <AbsoluteFill style={{ background: C.canvas, justifyContent: "center", padding: square ? "0 70px" : "0 220px", gap: 30 * fs }}>
      <Row show={rise(f, 0)}><div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 30 * fs, color: C.accent }}>Evals · 1 of 2</div></Row>
      <Row show={rise(f, 4)}><div style={{ fontFamily: FONT, fontWeight: 700, fontSize: 64 * fs, letterSpacing: "-0.03em", color: C.text, lineHeight: 1.1 }}>Code checks for what can be measured</div></Row>
      <Row show={rise(f, 12)}><div style={{ fontFamily: FONT, fontSize: 34 * fs, color: C.muted }}>46 test cases from the failure modes I found reading real answers. Each check passes or fails, with no AI marking AI:</div></Row>
      <div style={{ display: "grid", gridTemplateColumns: square ? "1fr" : "1fr 1fr", gap: "10px 40px" }}>
        {checks.map((c, i) => <Row key={c} show={rise(f, 20 + i * 4)}><div style={{ fontFamily: FONT, fontSize: 32 * fs, color: C.text }}><span style={{ color: C.pass }}>✓ </span>{c}</div></Row>)}
      </div>
      <Row show={rise(f, 52)}><div style={{ fontFamily: FONT, fontSize: 34 * fs, color: C.text, marginTop: 10 }}>Caught: white balance moving the wrong way. <span style={{ color: C.accent, fontWeight: 600 }}>4 of 12 wrong → 16 of 16 right.</span></div></Row>
    </AbsoluteFill>
  );
};

/** Evals, part 2: LLM judges for what needs eyes, calibrated against my labels on unseen items. */
export const EvalsJudgeCard: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const fs = square ? 0.86 : 1;
  const bar = (label: string, v: number, start: number) => {
    const w = rise(f, start, 16) * v;
    return (
      <div style={{ display: "flex", alignItems: "center", gap: 14 }}>
        <div style={{ fontFamily: MONO, fontSize: 24 * fs, color: C.muted, width: 56 * fs }}>{label}</div>
        <div style={{ position: "relative", height: 16, width: 260 * fs, borderRadius: 8, background: "#2a2a2e" }}>
          <div style={{ position: "absolute", left: 0, top: 0, bottom: 0, width: `${w}%`, borderRadius: 8, background: C.accent }} />
          <div style={{ position: "absolute", left: `${80}%`, top: -5, bottom: -5, width: 2, background: C.text, opacity: 0.55 }} />
        </div>
        <div style={{ fontFamily: MONO, fontSize: 26 * fs, color: C.text, fontVariantNumeric: "tabular-nums", width: 70 * fs }}>{Math.round(w)}%</div>
      </div>
    );
  };
  const judge = (name: string, tpr: number, tnr: number, start: number) => (
    <Row show={rise(f, start)} style={{ display: "flex", flexDirection: "column", gap: 10 }}>
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 32 * fs, color: C.text }}>{name}</div>
      {bar("TPR", tpr, start + 6)}
      {bar("TNR", tnr, start + 10)}
    </Row>
  );
  return (
    <AbsoluteFill style={{ background: C.canvas, justifyContent: "center", padding: square ? "0 70px" : "0 220px", gap: 26 * fs }}>
      <Row show={rise(f, 0)}><div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 30 * fs, color: C.accent }}>Evals · 2 of 2</div></Row>
      <Row show={rise(f, 4)}><div style={{ fontFamily: FONT, fontWeight: 700, fontSize: 64 * fs, letterSpacing: "-0.03em", color: C.text, lineHeight: 1.1 }}>LLM judges for what needs eyes</div></Row>
      <Row show={rise(f, 12)}><div style={{ fontFamily: FONT, fontSize: 32 * fs, color: C.muted }}>I labelled 199 examples by hand. Each judge was tuned on some, then measured once on ones it hadn’t seen. Only judges above the line run.</div></Row>
      <div style={{ display: "flex", gap: square ? 30 : 90, flexWrap: "wrap" }}>
        {judge("Is the pin on the thing its note names?", 93, 83, 22)}
        {judge("Is the coach’s observation true?", 91, 100, 30)}
      </div>
      <Row show={rise(f, 70)}><div style={{ fontFamily: FONT, fontSize: 32 * fs, color: C.text }}>Found: a coach that called well-exposed photos dark. After a prompt fix, its true observations went <span style={{ color: C.accent, fontWeight: 600 }}>67% → 91%</span>.</div></Row>
    </AbsoluteFill>
  );
};

/** The close: what it is built in, whose photos these are, and where to find me. */
export const CreditsCard: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const fs = square ? 0.9 : 1;
  return (
    <AbsoluteFill style={{ background: C.canvas, alignItems: "center", justifyContent: "center", flexDirection: "column", gap: 30 * fs }}>
      <Row show={rise(f, 0)}><Mark size={110 * fs} start={-40} /></Row>
      <Row show={rise(f, 4)}><div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 40 * fs, letterSpacing: "-0.015em", color: C.text }}>Built in Rust and Swift for macOS</div></Row>
      <Row show={rise(f, 18)} style={{ marginTop: 26 * fs, textAlign: "center" }}>
        <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 24 * fs, letterSpacing: "0.04em", color: C.faint }}>PHOTO CREDITS</div>
        <div style={{ fontFamily: FONT, fontSize: 26 * fs, color: C.muted, marginTop: 8, lineHeight: 1.45 }}>Sample raw files from the contributors to raw.pixls.us, CC0 1.0<br />Portraits by cottonbro studio on Pexels</div>
      </Row>
      <Row show={rise(f, 30)} style={{ marginTop: 22 * fs }}>
        <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 32 * fs, letterSpacing: "-0.01em", color: C.accent }}>linkedin.com/in/callumritchie</div>
      </Row>
    </AbsoluteFill>
  );
};
