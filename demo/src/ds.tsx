// The design-system beat: Fixtone's own tokens and components assemble on screen, then hand over to
// the app. Values are the design system's (tokens.json, the "Fixtone" design system), not approximations.
// Choreography: one group at a time (colours, then type, then components), each staggered 2-3 frames.
import React from "react";
import { AbsoluteFill, Easing, interpolate, useCurrentFrame } from "remotion";
import { FONT, MONO } from "./parts";

const T = {
  canvas: "#161618", s2: "#1b1b1d", s3: "#242427", s4: "#2e2e32", glass: "#232325", edge: "#ffffff1c",
  text: "#ededef", text2: "#a8a8b0", text3: "#8e8e96", onAccent: "#1a0b00", accent: "#ff8a2b",
  accentSubtle: "#ff8a2b29", track: "#ffffff29", control: "#ffffff14", border: "#ffffff1f",
};
const SWATCHES: [string, string][] = [
  ["bg-canvas", "#161618"], ["bg-surface-2", "#1b1b1d"], ["bg-surface-3", "#242427"], ["bg-surface-4", "#2e2e32"],
  ["text-primary", "#ededef"], ["text-secondary", "#a8a8b0"], ["accent", "#ff8a2b"], ["accent-pressed", "#e87416"],
  ["tone-shadow", "#3a3a40"], ["tone-mid", "#8e8e96"], ["tone-light", "#c4c4ca"], ["success", "#3dd68c"],
];
const TYPE: { name: string; size: number; weight: number; mono?: boolean; sample: string }[] = [
  { name: "display", size: 28, weight: 650, sample: "Import your first photos" },
  { name: "title", size: 17, weight: 600, sample: "Export 12 photos" },
  { name: "section", size: 13, weight: 600, sample: "Light" },
  { name: "body", size: 13, weight: 400, sample: "Masks apply adjustments to part of the photo." },
  { name: "value", size: 11.5, weight: 500, mono: true, sample: "+0.35  5600 K  −12" },
];
const EASE = Easing.bezier(0.23, 1, 0.32, 1);
const k = (f: number, a: number, len = 8) => interpolate(f, [a, a + len], [0, 1], { easing: EASE, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
const pop = (v: number): React.CSSProperties => ({ opacity: v, transform: `translateY(${(1 - v) * 10}px) scale(${0.96 + 0.04 * v})` });

const Slider: React.FC<{ label: string; value: string; fill: number; edited: boolean; at: number }> = ({ label, value, fill, edited, at }) => {
  const f = useCurrentFrame();
  const v = k(f, at), w = interpolate(f, [at + 4, at + 20], [0.5, fill], { easing: EASE, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const lo = Math.min(0.5, w), hi = Math.max(0.5, w);
  return (
    <div style={{ ...pop(v), height: 32 * 1.6, display: "flex", flexDirection: "column", justifyContent: "center", gap: 8 }}>
      <div style={{ display: "flex", justifyContent: "space-between", fontFamily: FONT, fontSize: 12 * 1.6, fontWeight: 500, color: T.text2 }}>
        <span>{label}</span><span style={{ fontFamily: MONO, color: edited ? T.text : T.text3 }}>{value}</span>
      </div>
      <div style={{ position: "relative", height: 4 * 1.6, borderRadius: 4, background: T.track }}>
        <div style={{ position: "absolute", left: `${lo * 100}%`, width: `${(hi - lo) * 100}%`, top: 0, bottom: 0, borderRadius: 4, background: T.accent }} />
        <div style={{ position: "absolute", left: `calc(${w * 100}% - 13px)`, top: -10, width: 26, height: 26, borderRadius: 13, background: "#fff", boxShadow: "0 1px 4px #0008" }} />
      </div>
    </div>
  );
};

export const DesignSystemScene: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const sw = 1 - k(f, 92, 10); // swatches and type step back as the components come in
  const comp = (a: number) => pop(k(f, a));
  const panelX = square ? 0 : 0;
  return (
    <AbsoluteFill style={{ background: T.canvas, fontFamily: FONT }}>
      <div style={{ position: "absolute", inset: 0, display: "flex", alignItems: "center", justifyContent: "center", gap: square ? 30 : 80, flexDirection: square ? "column" : "row", padding: square ? "60px 40px" : "0 120px" }}>
        {/* Colours, then type */}
        <div style={{ display: "flex", flexDirection: "column", gap: 34, opacity: 0.35 + 0.65 * sw, transform: `scale(${0.94 + 0.06 * sw})`, transformOrigin: "left center" }}>
          <div style={{ display: "grid", gridTemplateColumns: `repeat(${square ? 6 : 4}, auto)`, gap: 14 }}>
            {SWATCHES.map(([n, hex], i) => (
              <div key={n} style={{ ...pop(k(f, 4 + i * 2)), display: "flex", flexDirection: "column", gap: 6 }}>
                <div style={{ width: square ? 110 : 132, height: square ? 54 : 64, borderRadius: 10, background: hex, boxShadow: `inset 0 0 0 1px ${T.edge}` }} />
                <div style={{ fontFamily: MONO, fontSize: square ? 14 : 16, color: T.text2 }}>{n}</div>
              </div>
            ))}
          </div>
          {!square && (
            <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
              {TYPE.map((s, i) => (
                <div key={s.name} style={{ ...pop(k(f, 34 + i * 4)), display: "flex", alignItems: "baseline", gap: 22 }}>
                  <span style={{ fontFamily: MONO, fontSize: 15, color: T.text3, width: 90 }}>{s.name}</span>
                  <span style={{ fontFamily: s.mono ? MONO : FONT, fontSize: s.size * 1.7, fontWeight: s.weight, color: T.text, letterSpacing: s.size >= 17 ? "-0.01em" : 0 }}>{s.sample}</span>
                </div>
              ))}
            </div>
          )}
        </div>
        {/* Components assemble into an inspector panel */}
        <div style={{ ...comp(56), marginLeft: panelX, width: square ? 520 : 560, padding: 24, borderRadius: 26, background: T.glass, boxShadow: `0 12px 32px #00000066, inset 0 0 0 1px ${T.edge}`, display: "flex", flexDirection: "column", gap: 18 }}>
          <div style={{ ...comp(60), alignSelf: "center", display: "flex", padding: 4, borderRadius: 999, background: T.control }}>
            {["Library", "Develop"].map((m) => (
              <div key={m} style={{ fontSize: 20, fontWeight: 600, padding: "8px 22px", borderRadius: 999, background: m === "Develop" ? T.accent : "transparent", color: m === "Develop" ? T.onAccent : T.text2 }}>{m}</div>
            ))}
          </div>
          <div style={{ ...comp(66), fontSize: 13 * 1.6, fontWeight: 600, color: T.text, display: "flex", justifyContent: "space-between" }}>
            <span>Light</span><span style={{ width: 10, height: 10, borderRadius: 5, background: T.accent, alignSelf: "center" }} />
          </div>
          <Slider label="Exposure" value="+0.35" fill={0.535} edited at={70} />
          <Slider label="Contrast" value="+12" fill={0.56} edited at={74} />
          <Slider label="Highlights" value="−38" fill={0.31} edited at={78} />
          <Slider label="Shadows" value="0" fill={0.5} edited={false} at={82} />
          <div style={{ ...comp(88), display: "flex", gap: 8, flexWrap: "wrap" }}>
            {["Warmer", "Deeper reds", "Keep the sky"].map((c) => (
              <div key={c} style={{ fontSize: 18, padding: "6px 14px", borderRadius: 999, background: T.s3, color: T.text, boxShadow: `inset 0 0 0 1px ${T.border}` }}>{c}</div>
            ))}
          </div>
          <div style={{ ...comp(94), display: "flex", justifyContent: "flex-end", gap: 10 }}>
            <div style={{ fontSize: 19, fontWeight: 600, padding: "9px 20px", borderRadius: 999, background: T.s3, color: T.text, boxShadow: `inset 0 0 0 1px ${T.border}` }}>Discard</div>
            <div style={{ fontSize: 19, fontWeight: 600, padding: "9px 20px", borderRadius: 999, background: T.accent, color: T.onAccent }}>Apply 3</div>
          </div>
        </div>
      </div>
    </AbsoluteFill>
  );
};

