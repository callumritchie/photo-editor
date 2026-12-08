// The design-system beat: everything in Fixtone's design system on two dense screens. The point is that
// the system is structured and considered, not that every label is legible.
// - Foundations: every token, read straight from docs/design/tokens.json (so the reel can't drift from it).
// - Components: the app's own SwiftUI gallery (PE_GALLERY=1), with demo data and with worst-case data,
//   captured by scripts/capture-demo.sh and cut into tiles by scripts/gallery-tiles.py; then a states
//   matrix drawn from the same tokens and the button styles' rules in DesignSystem/Components.swift
//   (a snapshot can't hold a hover or a press, so these are drawn; a dash means the component has no
//   such state).
// Choreography: two pages, each building in reading order with a short stagger, then stepping back as
// the next starts; only one page moves at a time.
import React, { useEffect, useState } from "react";
import { AbsoluteFill, Easing, Img, Sequence, continueRender, delayRender, interpolate, staticFile, useCurrentFrame } from "remotion";
import tokens from "../../docs/design/tokens.json";
import { FONT, MONO } from "./parts";

type Tok = { name: string; value: string | { dark: string } };
const EASE = Easing.bezier(0.23, 1, 0.32, 1);
const k = (f: number, a: number, len = 8) =>
  interpolate(f, [a, a + len], [0, 1], { easing: EASE, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
const pop = (v: number): React.CSSProperties => ({ opacity: v, transform: `translateY(${(1 - v) * 8}px) scale(${0.97 + 0.03 * v})` });

const colours = (tokens.color.tokens as Tok[]).map((t) => ({ name: t.name, raw: typeof t.value === "string" ? t.value : t.value.dark }));
const resolve = (v: string): string => {
  const m = v.match(/^\{(.+)\}$/);
  return m ? resolve(colours.find((c) => c.name === m[1])?.raw ?? "#000") : v;
};
const SWATCHES = colours.map((c) => ({ name: c.name, hex: resolve(c.raw) }));
const hex = (name: string) => SWATCHES.find((s) => s.name === name)?.hex ?? "#f0f";
type Style = { name: string; fontSize: string; lineHeight: string; fontWeight: number; letterSpacing?: string; sample: string };
const FAMILIES = tokens.type.families as Record<string, string>;
const TYPE = (tokens.type.groups as { name: string; family: string; styles: Style[] }[]).flatMap((g) => g.styles.map((s) => ({ ...s, family: g.family })));
const scale = (key: "spacing" | "radius" | "shadow" | "size") => tokens[key].tokens as { name: string; value: string }[];
const px = (v: string) => parseFloat(v);
const SCALES = { spacing: scale("spacing"), radius: scale("radius"), shadow: scale("shadow"), size: scale("size") };
const TOKEN_COUNT = SWATCHES.length + Object.values(SCALES).reduce((n, s) => n + s.length, 0);

// Pages: [start, end] in frames; each steps back over its last 10 frames while the next comes in.
export const DS_FRAMES = 300;
const PAGES = { foundations: [0, 135], components: [125, DS_FRAMES] } as const;
const pageStyle = (f: number, [a, b]: readonly [number, number]): React.CSSProperties | null => {
  if (f < a || f >= b) return null;
  const out = b >= DS_FRAMES ? 0 : k(f, b - 10, 10);
  return { opacity: 1 - out, transform: `scale(${1 - 0.03 * out})` };
};

const Header: React.FC<{ title: string; count: string; square: boolean }> = ({ title, count, square }) => (
  <div style={{ ...pop(k(useCurrentFrame(), 0)), display: "flex", alignItems: "baseline", gap: 14, marginBottom: square ? 18 : 26 }}>
    <span style={{ fontFamily: FONT, fontWeight: 700, fontSize: square ? 40 : 46, letterSpacing: "-0.02em", color: "#ededef" }}>{title}</span>
    <span style={{ fontFamily: MONO, fontSize: square ? 18 : 21, color: "#8e8e96" }}>{count}</span>
  </div>
);
const Label: React.FC<{ children: React.ReactNode }> = ({ children }) => (
  <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: 15, color: "#a8a8b0", marginBottom: 8, letterSpacing: "0.01em" }}>{children}</div>
);
const CHECK = "repeating-conic-gradient(#3a3a40 0% 25%, #242427 0% 50%) 0 0 / 10px 10px";

// ---- Foundations: colour wall, scales and the type ramp, left to right ----
const Foundations: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const sw = square ? 46 : 52;
  const colourWall = (
    <div>
      <Label>Colour · {SWATCHES.length}</Label>
      <div style={{ display: "grid", gridTemplateColumns: `repeat(10, ${sw}px)`, gap: 6 }}>
        {SWATCHES.map((s, i) => (
          <div key={s.name} style={{ ...pop(k(f, 4 + i * 0.7)) }}>
            <div style={{ height: square ? 24 : 34, borderRadius: 6, background: CHECK, overflow: "hidden", boxShadow: "inset 0 0 0 1px #ffffff1c" }}>
              <div style={{ width: "100%", height: "100%", background: s.hex }} />
            </div>
            <div style={{ fontFamily: MONO, fontSize: 7.5, color: "#74747c", marginTop: 3, whiteSpace: "nowrap", overflow: "hidden" }}>{s.name}</div>
          </div>
        ))}
      </div>
    </div>
  );
  const at = 40;
  const scales = (
    <div style={{ ...pop(k(f, at)), display: "flex", flexDirection: "column", gap: 16, width: square ? 300 : 290 }}>
      <div>
        <Label>Spacing · {SCALES.spacing.length}</Label>
        <div style={{ display: "flex", alignItems: "flex-end", gap: 8, height: 70 }}>
          {SCALES.spacing.map((s) => <div key={s.name} style={{ width: 22, height: px(s.value) * 2, borderRadius: 3, background: "#ff8a2b" }} />)}
        </div>
      </div>
      <div>
        <Label>Radius · {SCALES.radius.length}</Label>
        <div style={{ display: "flex", gap: 8 }}>
          {SCALES.radius.map((r) => <div key={r.name} style={{ width: 28, height: 28, background: "#2e2e32", boxShadow: "inset 0 0 0 1.5px #ffffff3d", borderTopLeftRadius: Math.min(px(r.value) * 1.4, 28) }} />)}
        </div>
      </div>
      <div>
        <Label>Shadow · {SCALES.shadow.length}</Label>
        <div style={{ display: "flex", gap: 14, padding: "12px 14px", borderRadius: 10, background: "#4a4a52" }}>
          {SCALES.shadow.map((s) => <div key={s.name} style={{ width: 56, height: 36, borderRadius: 8, background: "#2e2e32", boxShadow: s.value }} />)}
        </div>
      </div>
      <div>
        <Label>Size · {SCALES.size.length}</Label>
        <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
          {SCALES.size.map((s) => <div key={s.name} style={{ height: 4, width: Math.max(4, px(s.value) * 0.9), borderRadius: 2, background: "#8e8e96" }} />)}
        </div>
      </div>
    </div>
  );
  const z = square ? 1.4 : 1.6;
  const type = (
    <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
      <Label>Type · {TYPE.length} styles, {Object.keys(FAMILIES).length} families</Label>
      {TYPE.map((s, i) => (
        <div key={s.name} style={{ ...pop(k(f, 62 + i * 3)), display: "flex", alignItems: "baseline", gap: 14 }}>
          <span style={{ fontFamily: MONO, fontSize: 11, color: "#74747c", width: 58, flexShrink: 0 }}>{s.name}</span>
          <span style={{ fontFamily: s.family === "mono" ? MONO : FONT, fontSize: px(s.fontSize) * z, fontWeight: s.fontWeight, color: "#ededef", whiteSpace: "nowrap" }}>{s.sample}</span>
        </div>
      ))}
    </div>
  );
  return (
    <div>
      <Header title="Foundations" count={`${TOKEN_COUNT} tokens · ${TYPE.length} type styles`} square={square} />
      {square ? (
        <div style={{ display: "flex", flexDirection: "column", gap: 26 }}>
          {colourWall}
          <div style={{ display: "flex", gap: 36 }}>{scales}{type}</div>
        </div>
      ) : (
        <div style={{ display: "flex", gap: 56, alignItems: "flex-start" }}>{colourWall}{scales}{type}</div>
      )}
    </div>
  );
};

// ---- Components: the gallery with demo data and worst-case data, then every state ----
const SET = [["inspector", "curve"], ["buttons", "icons", "marks", "title", "hud"], ["toasts", "empty", "nomatch"]];

function useTiles(): Record<string, [number, number]> | null {
  const [sizes, setSizes] = useState<Record<string, [number, number]> | null>(null);
  const [handle] = useState(() => delayRender("gallery tiles"));
  useEffect(() => {
    fetch(staticFile("frames/gallery/tiles.json")).then((r) => r.json()).then((j) => { setSizes(j); continueRender(handle); })
      .catch(() => continueRender(handle));
  }, [handle]);
  return sizes;
}

const TileSet: React.FC<{ sizes: Record<string, [number, number]>; prefix: string; s: number; at: number; label: string }> = ({ sizes, prefix, s, at, label }) => {
  const f = useCurrentFrame();
  const order = SET.flat();
  return (
    <div>
      <div style={{ ...pop(k(f, at)) }}><Label>{label}</Label></div>
      <div style={{ display: "flex", gap: 10, alignItems: "flex-start" }}>
        {SET.map((col, ci) => (
          <div key={ci} style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            {col.filter((n) => sizes[prefix + n]).map((n) => (
              <div key={n} style={{ ...pop(k(f, at + 4 + order.indexOf(n) * 2.5, 10)) }}>
                <Img src={staticFile(`frames/gallery/${prefix}${n}.png`)} style={{ width: sizes[prefix + n][0] * s, height: sizes[prefix + n][1] * s, display: "block" }} />
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
};

type Cell = React.CSSProperties | null;
const STATES = ["Default", "Hover", "Pressed", "On", "Disabled", "Focus"] as const;
const ring: React.CSSProperties = { boxShadow: `0 0 0 1px ${hex("bg-surface-1")}, 0 0 0 3px ${hex("accent")}` };
const pill = (fill: string, color: string, border?: string): React.CSSProperties =>
  ({ background: fill, color, boxShadow: border ? `inset 0 0 0 1px ${border}` : undefined });
// Per component: its look in each state (null: the component has no such state), from Components.swift.
const ROWS: { name: string; text: string; round?: boolean; cells: Cell[] }[] = (() => {
  const press: React.CSSProperties = { transform: "scale(0.97)" };
  const off: React.CSSProperties = { opacity: 0.4 };
  const btn = (base: React.CSSProperties, pressed: string): Cell[] =>
    [base, null, { ...base, background: pressed, ...press }, null, { ...base, ...off }, { ...base, ...ring }];
  const primary = pill(hex("accent"), hex("text-on-accent"));
  const neutral = pill(hex("bg-surface-3"), hex("text-primary"));
  const secondary = pill("transparent", hex("text-primary"), hex("border-default"));
  const ghost = pill("transparent", hex("text-secondary"));
  const danger = pill("transparent", hex("danger"), hex("border-default"));
  const icon = pill("transparent", hex("text-secondary"));
  const chip = pill("transparent", hex("text-secondary"), hex("border-default"));
  return [
    { name: "Primary", text: "Export", cells: btn(primary, hex("accent-pressed")) },
    { name: "Neutral", text: "Build", cells: btn(neutral, hex("bg-surface-4")) },
    { name: "Secondary", text: "Cancel", cells: btn(secondary, hex("bg-surface-3")) },
    { name: "Ghost", text: "Reset", cells: btn(ghost, hex("bg-surface-3")) },
    { name: "Danger", text: "Remove", cells: btn(danger, hex("bg-surface-3")) },
    { name: "Icon button", text: "↺", round: true, cells: [icon, { ...icon, background: hex("bg-surface-3"), color: hex("text-primary") },
      { ...icon, background: hex("bg-surface-3"), ...press }, { ...icon, background: hex("accent-subtle"), color: hex("accent") }, { ...icon, opacity: 0.35 }, { ...icon, ...ring }] },
    { name: "Filter chip", text: "Soft focus", cells: [chip, null, null, { ...chip, background: hex("accent-subtle"), color: hex("text-primary"), boxShadow: `inset 0 0 0 1px ${hex("accent")}` }, null, { ...chip, ...ring }] },
  ];
})();

const StatesMatrix: React.FC<{ at: number; square: boolean }> = ({ at, square }) => {
  const f = useCurrentFrame();
  const cw = square ? 104 : 88;
  return (
    <div>
      <div style={{ ...pop(k(f, at)) }}><Label>States</Label></div>
      <div style={{ display: "grid", gridTemplateColumns: `${square ? 96 : 84}px repeat(${STATES.length}, ${cw}px)`, rowGap: 7, columnGap: 6, alignItems: "center" }}>
        <div />
        {STATES.map((s) => <div key={s} style={{ ...pop(k(f, at + 2)), fontFamily: MONO, fontSize: 11, color: "#8e8e96" }}>{s}</div>)}
        {ROWS.map((r, ri) => (
          <React.Fragment key={r.name}>
            <div style={{ ...pop(k(f, at + 4 + ri * 3)), fontFamily: FONT, fontSize: 12, color: "#a8a8b0" }}>{r.name}</div>
            {r.cells.map((c, ci) => (
              <div key={ci} style={{ ...pop(k(f, at + 4 + ri * 3 + ci)) }}>
                {c ? (
                  <div style={{ display: "inline-flex", alignItems: "center", justifyContent: "center", height: 24, minWidth: r.round ? 24 : undefined,
                    padding: r.round ? 0 : "0 12px", borderRadius: 999, fontFamily: FONT, fontSize: 11.5, fontWeight: r.name === "Primary" ? 600 : 500, ...c }}>{r.text}</div>
                ) : <div style={{ fontFamily: MONO, fontSize: 12, color: "#3a3a40" }}>—</div>}
              </div>
            ))}
          </React.Fragment>
        ))}
      </div>
    </div>
  );
};

const Components: React.FC<{ square: boolean }> = ({ square }) => {
  const sizes = useTiles();
  if (!sizes) return null;
  const s = square ? 0.19 : 0.235;
  const sets = (
    <div style={{ display: "flex", gap: square ? 28 : 36, alignItems: "flex-start" }}>
      <TileSet sizes={sizes} prefix="" s={s} at={6} label="Demo data" />
      <TileSet sizes={sizes} prefix="w-" s={s} at={40} label="Worst-case data" />
    </div>
  );
  return (
    <div>
      <Header title="Components" count="the app's own SwiftUI views, then every state" square={square} />
      {square ? (
        <>{sets}<div style={{ marginTop: 18 }}><StatesMatrix at={80} square /></div></>
      ) : (
        <div style={{ display: "flex", gap: 48, alignItems: "flex-start" }}>{sets}<StatesMatrix at={80} square={false} /></div>
      )}
    </div>
  );
};

export const DesignSystemScene: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const wrap = (p: readonly [number, number], node: React.ReactNode) => {
    const st = pageStyle(f, p);
    return st && <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", paddingBottom: square ? 80 : 70, ...st }}>{node}</AbsoluteFill>;
  };
  return (
    <AbsoluteFill style={{ background: "#161618", fontFamily: FONT }}>
      {wrap(PAGES.foundations, <Foundations square={square} />)}
      {wrap(PAGES.components, <Sub from={PAGES.components[0]}><Components square={square} /></Sub>)}
    </AbsoluteFill>
  );
};

/** Shifts useCurrentFrame for its children, so a page's stagger starts at 0. */
const Sub: React.FC<{ from: number; children: React.ReactNode }> = ({ from, children }) => (
  <Sequence from={from} layout="none">{children}</Sequence>
);
