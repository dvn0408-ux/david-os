// The tier is visible on every number. Law 1.
const labels: Record<string, string> = {
  measured: "measured",
  derived: "derived",
  self_reported: "self-reported",
  estimated: "estimated",
  unmeasured: "unmeasured",
};

export function Tier({ tier }: { tier: keyof typeof labels }) {
  return (
    <span className="ml-2 rounded border border-line px-1.5 py-0.5 align-middle font-mono text-[11px] uppercase tracking-wide text-muted">
      {labels[tier] ?? tier}
    </span>
  );
}
