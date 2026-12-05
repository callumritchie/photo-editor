// The design-system beat: everything in Fixtone's design system, read from its source of truth.
// Tokens come straight from docs/design/tokens.json (so the reel can't drift from the file); the
// components are the app's own SwiftUI gallery (PE_GALLERY=1), captured by scripts/capture-demo.sh and
// cut into tiles by scripts/gallery-tiles.py.
// Choreography: four pages, one idea each (colour, then space/radius/shadow/size, then type, then
// components). A page builds in reading order with a short stagger, holds, and steps back (fade and a
// slight scale down) as the next one starts; only one page moves at a time.
import React, { useEffect, useState } from "react";
import { AbsoluteFill, Easing, Img, continueRender, delayRender, interpolate, staticFile, useCurrentFrame } from "remotion";
import tokens from "../../docs/design/tokens.json";
import { FONT, MONO } from "./parts";

type Tok = { name: string; value: string | { dark: string } };
const EASE = Easing.bezier(0.23, 1, 0.32, 1);
const k = (f: number, a: number, len = 8) =>
  interpolate(f, [a, a + len], [0, 1], { easing: EASE, extrapolateLeft: "clamp", extrapolateRight: "clamp" });
const pop = (v: number): React.CSSProperties => ({ opacity: v, transform: `translateY(${(1 - v) * 10}px) scale(${0.97 + 0.03 * v})` });

const colours = (tokens.color.tokens as Tok[]).map((t) => {
  const raw = typeof t.value === "string" ? t.value : t.value.dark;
  return { name: t.name, raw };
});
const resolve = (v: string): string => {
  const m = v.match(/^\{(.+)\}$/);
  return m ? resolve(colours.find((c) => c.name === m[1])?.raw ?? "#000") : v;
};
const SWATCHES = colours.map((c) => ({ name: c.name, hex: resolve(c.raw) }));
type Style = { name: string; fontSize: string; lineHeight: string; fontWeight: number; letterSpacing?: string; sample: string };
const FAMILIES = tokens.type.families as Record<string, string>;
const TYPE = (tokens.type.groups as { name: string; family: string; styles: Style[] }[])
  .flatMap((g) => g.styles.map((s) => ({ ...s, group: g.name, family: g.family })));
const scale = (key: "spacing" | "radius" | "shadow" | "size") => (tokens[key].tokens as { name: string; value: string }[]);
const px = (v: string) => parseFloat(v);

// Pages: [start, end] in frames. Each page exits over its last 10 frames while the next enters.
const PAGES = { colour: [0, 112], scales: [102, 192], type: [182, 272], components: [262, 420] } as const;
const page = (f: number, [a, b]: readonly [number, number]): React.CSSProperties | null => {
  if (f < a || f >= b) return null;
  const out = k(f, b - 10, 10);
  return { opacity: 1 - out, transform: `scale(${1 - 0.03 * out})` };
};

const Header: React.FC<{ title: string; count: string; at: number; square: boolean }> = ({ title, count, at, square }) => {
  const v = k(useCurrentFrame(), at);
  return (
    <div style={{ ...pop(v), display: "flex", alignItems: "baseline", gap: 16, marginBottom: square ? 22 : 30 }}>
      <span style={{ fontFamily: FONT, fontWeight: 700, fontSize: square ? 44 : 52, letterSpacing: "-0.02em", color: "#ededef" }}>{title}</span>
      <span style={{ fontFamily: MONO, fontSize: square ? 22 : 24, color: "#8e8e96" }}>{count}</span>
    </div>
  );
};

// A checkerboard under each swatch, so the translucent tokens (glass, scrims, borders) read as translucent.
const CHECK = "repeating-conic-gradient(#3a3a40 0% 25%, #242427 0% 50%) 0 0 / 14px 14px";

const ColourPage: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const cols = square ? 7 : 10;
  const w = square ? 132 : 158, h = square ? 36 : 58;
  return (
    <div>
      <Header title="Colour" count={`${SWATCHES.length} tokens`} at={0} square={square} />
      <div style={{ display: "grid", gridTemplateColumns: `repeat(${cols}, ${w}px)`, gap: square ? "10px 12px" : "14px 16px" }}>
        {SWATCHES.map((s, i) => (
          <div key={s.name} style={{ ...pop(k(f, 6 + i * 1.1)), display: "flex", flexDirection: "column", gap: 6 }}>
            <div style={{ height: h, borderRadius: 8, background: CHECK, overflow: "hidden", boxShadow: "inset 0 0 0 1px #ffffff1c" }}>
              <div style={{ width: "100%", height: "100%", background: s.hex }} />
            </div>
            <div style={{ fontFamily: MONO, fontSize: square ? 12 : 13.5, color: "#a8a8b0", whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>{s.name}</div>
          </div>
        ))}
      </div>
    </div>
  );
};

const ScalesPage: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame() - PAGES.scales[0];
  const z = square ? 1.6 : 2; // drawn at 2x so 4px reads on screen
  const label = (n: string, v: string) => (
    <div style={{ display: "flex", justifyContent: "space-between", gap: 12, fontFamily: MONO, fontSize: square ? 13 : 15, color: "#a8a8b0", width: "100%" }}>
      <span>{n}</span><span style={{ color: "#8e8e96" }}>{v}</span>
    </div>
  );
  const col = (title: string, i: number, body: React.ReactNode) => (
    <div style={{ ...pop(k(f, 4 + i * 6)), display: "flex", flexDirection: "column", gap: square ? 12 : 16, width: square ? 230 : 330 }}>
      <div style={{ fontFamily: FONT, fontWeight: 600, fontSize: square ? 22 : 26, color: "#ededef" }}>{title} <span style={{ fontFamily: MONO, fontWeight: 400, fontSize: square ? 16 : 18, color: "#8e8e96" }}>{scale(title.toLowerCase() as "spacing").length}</span></div>
      {body}
    </div>
  );
  const sp = scale("spacing"), ra = scale("radius"), sh = scale("shadow"), sz = scale("size");
  const maxSize = Math.max(...sz.map((s) => px(s.value)));
  return (
    <div>
      <Header title="Space, radius, shadow, size" count={`${sp.length + ra.length + sh.length + sz.length} tokens`} at={0} square={square} />
      <div style={{ display: "flex", gap: square ? 24 : 48, flexWrap: square ? "wrap" : "nowrap", alignItems: "flex-start" }}>
        {col("Spacing", 0, sp.map((s) => (
          <div key={s.name} style={{ display: "flex", flexDirection: "column", gap: 5 }}>
            {label(s.name, s.value)}
            <div style={{ height: 10, width: px(s.value) * z * 2.5, borderRadius: 3, background: "#ff8a2b" }} />
          </div>
        )))}
        {col("Radius", 1, (
          <div style={{ display: "grid", gridTemplateColumns: "repeat(4, 1fr)", gap: 12 }}>
            {ra.map((r) => (
              <div key={r.name} style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: 6 }}>
                <div style={{ width: square ? 44 : 60, height: square ? 44 : 60, background: "#2e2e32", boxShadow: "inset 0 0 0 1.5px #ffffff3d",
                  borderTopLeftRadius: Math.min(px(r.value) * z, 60) }} />
                <div style={{ fontFamily: MONO, fontSize: square ? 11 : 12.5, color: "#a8a8b0" }}>{r.name.replace("radius-", "")}</div>
              </div>
            ))}
          </div>
        ))}
        {col("Shadow", 2, sh.map((s) => (
          // On a lighter ground: these are dark shadows, invisible on the canvas itself.
          <div key={s.name} style={{ display: "flex", alignItems: "center", gap: 16, padding: "12px 14px", borderRadius: 12, background: "#4a4a52" }}>
            <div style={{ width: square ? 60 : 84, height: square ? 38 : 50, borderRadius: 10, background: "#2e2e32", boxShadow: s.value, flexShrink: 0 }} />
            <div style={{ fontFamily: MONO, fontSize: square ? 13 : 15, color: "#ededef" }}>{s.name}</div>
          </div>
        )))}
        {col("Size", 3, sz.map((s) => (
          <div key={s.name} style={{ display: "flex", flexDirection: "column", gap: 3 }}>
            {label(s.name, s.value)}
            <div style={{ height: 5, width: `${(px(s.value) / maxSize) * 100}%`, minWidth: 3, borderRadius: 3, background: "#8e8e96" }} />
          </div>
        )))}
      </div>
    </div>
  );
};

const TypePage: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame() - PAGES.type[0];
  const z = square ? 1.9 : 2.3;
  return (
    <div>
      <Header title="Type" count={`${TYPE.length} styles · ${Object.keys(FAMILIES).length} families`} at={0} square={square} />
      <div style={{ display: "flex", flexDirection: "column", gap: square ? 12 : 14 }}>
        {TYPE.map((s, i) => (
          <div key={s.name} style={{ ...pop(k(f, 4 + i * 3)), display: "flex", alignItems: "baseline", gap: square ? 18 : 28 }}>
            <span style={{ fontFamily: MONO, fontSize: square ? 15 : 17, color: "#8e8e96", width: square ? 90 : 110, flexShrink: 0 }}>{s.name}</span>
            <span style={{ fontFamily: s.family === "mono" ? MONO : FONT, fontSize: px(s.fontSize) * z, fontWeight: s.fontWeight,
              letterSpacing: s.letterSpacing ? `${px(s.letterSpacing) * z}px` : 0, color: "#ededef", whiteSpace: "nowrap" }}>{s.sample}</span>
            <span style={{ fontFamily: MONO, fontSize: square ? 13 : 15, color: "#74747c", whiteSpace: "nowrap" }}>{px(s.fontSize)}/{px(s.lineHeight)} · {s.fontWeight}</span>
          </div>
        ))}
      </div>
    </div>
  );
};

// Tiles, in the order they build: the inspector first (the heart of the app), then the controls, then
// feedback and empty states. Each column is laid out top to bottom.
const COLUMNS_WIDE = [["inspector", "curve"], ["buttons", "icons", "marks", "title"], ["toasts", "hud"], ["empty", "nomatch"]];
const COLUMNS_SQUARE = [["inspector", "curve", "title"], ["buttons", "icons", "marks", "hud", "toasts"], ["empty", "nomatch"]];

function useTiles(): Record<string, [number, number]> | null {
  const [sizes, setSizes] = useState<Record<string, [number, number]> | null>(null);
  const [handle] = useState(() => delayRender("gallery tiles"));
  useEffect(() => {
    fetch(staticFile("frames/gallery/tiles.json")).then((r) => r.json()).then((j) => { setSizes(j); continueRender(handle); })
      .catch(() => continueRender(handle));
  }, [handle]);
  return sizes;
}

const ComponentsPage: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame() - PAGES.components[0];
  const sizes = useTiles();
  if (!sizes) return null;
  const cols = square ? COLUMNS_SQUARE : COLUMNS_WIDE;
  const s = square ? 0.33 : 0.46; // tiles are 2x captures
  const order = cols.flat();
  const drift = interpolate(f, [30, 158], [1, 1.025], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <div>
      <Header title="Components" count={`the app's own, in SwiftUI`} at={0} square={square} />
      <div style={{ display: "flex", gap: square ? 26 : 36, alignItems: "flex-start", transform: `scale(${drift})`, transformOrigin: "50% 30%" }}>
        {cols.map((col, ci) => (
          <div key={ci} style={{ display: "flex", flexDirection: "column", gap: square ? 14 : 20 }}>
            {col.filter((n) => sizes[n]).map((n) => (
              <div key={n} style={{ ...pop(k(f, 6 + order.indexOf(n) * 4, 10)) }}>
                <Img src={staticFile(`frames/gallery/${n}.png`)} style={{ width: sizes[n][0] * s, height: sizes[n][1] * s, display: "block" }} />
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
};

export const DesignSystemScene: React.FC<{ square: boolean }> = ({ square }) => {
  const f = useCurrentFrame();
  const wrap = (p: readonly [number, number], node: React.ReactNode) => {
    const st = page(f, p);
    return st && (
      <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", paddingBottom: square ? 70 : 60, ...st }}>{node}</AbsoluteFill>
    );
  };
  return (
    <AbsoluteFill style={{ background: "#161618", fontFamily: FONT }}>
      {wrap(PAGES.colour, <ColourPage square={square} />)}
      {wrap(PAGES.scales, <ScalesPage square={square} />)}
      {wrap(PAGES.type, <TypePage square={square} />)}
      {wrap(PAGES.components, <ComponentsPage square={square} />)}
    </AbsoluteFill>
  );
};
