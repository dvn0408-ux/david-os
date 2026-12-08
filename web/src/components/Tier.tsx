// The tier mark. Law 2: the surface declares what is real, so the mark is on
// every number, small and always present. Five glyphs, one per tier, so the
// eye learns them without reading; the word follows unless glyphOnly.
//
//   measured       ● filled: a sensor or a bank saw it
//   derived        ◐ half: computed from measured lines
//   self_reported  ○ ring: David said so
//   estimated      ◌ dotted ring: a guess with a method
//   unmeasured     – dash: the ledger holds nothing

export type TierName = "measured" | "derived" | "self_reported" | "estimated" | "unmeasured";

const marks: Record<TierName, { glyph: string; word: string }> = {
  measured: { glyph: "●", word: "measured" },
  derived: { glyph: "◐", word: "derived" },
  self_reported: { glyph: "○", word: "self-reported" },
  estimated: { glyph: "◌", word: "estimated" },
  unmeasured: { glyph: "–", word: "unmeasured" },
};

export function Tier({ tier, glyphOnly = false }: { tier: TierName | string; glyphOnly?: boolean }) {
  const m = marks[tier as TierName] ?? { glyph: "?", word: String(tier) };
  return (
    <span
      className="tier inline-flex shrink-0 items-center gap-1 align-middle font-mono text-[11px] leading-none text-muted"
      title={m.word}
      aria-label={glyphOnly ? m.word : undefined}
    >
      <span aria-hidden className="text-[10px]">{m.glyph}</span>
      {glyphOnly ? null : <span className="uppercase tracking-[0.06em]">{m.word}</span>}
    </span>
  );
}
