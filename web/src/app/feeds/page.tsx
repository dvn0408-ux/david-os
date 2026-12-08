// Feeds: every event kind with its last-seen time, expected gap and status
// (red when stale), the tier legend, the latest check results with verdict
// and detail, and the bank alerts the parser could not read. Reached from
// Setup and Money, not a tab. Brief 13.1 and 15.

import { Empty, Legend, Notice, Row, Rows, Screen, Section, Stale, ageText, clock, dayText, type TierName } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata = { title: "Feeds" };

type Feed = {
  kind: string;
  area: string | null;
  last_seen_at: string | null;
  expected_gap: string | null;
  status: "ok" | "stale" | "never" | string;
  tier: TierName;
};
type Check = { check_key: string; verdict: "PASS" | "FAIL" | "DID_NOT_RUN" | string; ran_at: string | null; detail: unknown };
type Unreadable = { id?: string; kind?: string; occurred_at?: string; raw?: string; app?: string; payload?: { raw?: string; app?: string } };
type Feeds = { feeds: Feed[]; checks: Check[]; unreadable: Unreadable[] };

const verdictState = { PASS: "ok", FAIL: "bad", DID_NOT_RUN: "muted" } as const;

// A Postgres interval as the phone would say it: "26 h", "3 days", "90 min".
function gapText(gap: string | null): string | null {
  if (!gap) return null;
  const m = gap.match(/^(?:(\d+) days? ?)?(?:(\d+):(\d+):(\d+))?$/);
  if (!m) return gap;
  const days = Number(m[1] ?? 0);
  const hours = days * 24 + Number(m[2] ?? 0);
  const minutes = Number(m[3] ?? 0);
  if (hours === 0) return `${minutes} min`;
  if (hours % 24 === 0 && minutes === 0 && hours >= 48) return `${hours / 24} days`;
  return minutes ? `${hours} h ${minutes} min` : `${hours} h`;
}

function detailText(d: unknown): string {
  if (d === null || d === undefined) return "";
  if (typeof d === "string") return d;
  if (typeof d === "object") {
    const o = d as Record<string, unknown>;
    if (Object.keys(o).length === 0) return "";
    return Object.entries(o)
      .map(([k, v]) => `${k}: ${typeof v === "object" ? JSON.stringify(v) : String(v)}`)
      .join(" · ");
  }
  return String(d);
}

export default async function FeedsPage() {
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("feeds");
  const s = (data ?? null) as Feeds | null;
  const missing = !!error && (error.code === "PGRST202" || error.code === "42883");
  const now = new Date();

  const stale = s?.feeds.filter((f) => f.status === "stale") ?? [];
  const seen = s?.feeds.filter((f) => f.status !== "never") ?? [];
  const never = s?.feeds.filter((f) => f.status === "never") ?? [];
  const failed = s?.checks.filter((c) => c.verdict === "FAIL") ?? [];

  const next =
    stale.length > 0
      ? { label: `Fix ${stale[0].kind}: open Setup`, href: "/setup" }
      : failed.length > 0
        ? { label: `A check failed: ${failed[0].check_key}`, href: "/feeds#checks" }
        : { label: "Back to Setup", href: "/setup" };

  return (
    <Screen
      title="Feeds"
      subtitle={s ? `${seen.length} of ${s.feeds.length} kinds have reported. ${stale.length} stale.` : "The ledger could not say which feeds are alive."}
      next={next}
    >
      {error && !missing && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {missing && <Notice kind="warn">The feeds view is not on the server yet. Nothing below is measured.</Notice>}
      {stale.length > 0 && (
        <Notice kind="bad">
          {stale.length === 1 ? "One feed is silent past its gap" : `${stale.length} feeds are silent past their gaps`}: {stale.map((f) => f.kind).join(", ")}.
        </Notice>
      )}

      <Section title="Reporting" aside={<span>{seen.length}</span>}>
        {seen.length === 0 && <Empty what="No kind has reported." how="Tap DOS Config on the phone; the heartbeat is the first line." />}
        {seen.length > 0 && (
          <Rows>
            {seen.map((f) => (
              <Row
                key={f.kind}
                title={<span className="font-mono text-[15px]">{f.kind}</span>}
                meta={[
                  f.last_seen_at ? `last ${dayText(f.last_seen_at)} ${clock(f.last_seen_at)}` : "never",
                  f.expected_gap ? `expected every ${gapText(f.expected_gap)}` : "no expected gap",
                  f.area,
                ]
                  .filter(Boolean)
                  .join(" · ")}
                tier={f.tier}
                // The server judged staleness against the kind's own gap, so the badge follows its verdict, not a fixed age.
                trailing={<Stale asOf={f.last_seen_at} now={now} warnAfterMinutes={f.status === "stale" ? -1 : Number.MAX_SAFE_INTEGER} />}
                state={f.status === "stale" ? "bad" : "ok"}
                href={`/timeline?day=${f.last_seen_at ? dayKeyOf(f.last_seen_at) : ""}`}
              />
            ))}
          </Rows>
        )}
      </Section>

      <Section title="Never reported" aside={<span>{never.length}</span>}>
        {never.length === 0 && s && <Empty what="Every registered kind has reported at least once." how="Nothing to do here." />}
        {never.length > 0 && (
          <Rows>
            {never.map((f) => (
              <Row
                key={f.kind}
                title={<span className="font-mono text-[15px]">{f.kind}</span>}
                meta={[f.area, f.expected_gap ? `expected every ${gapText(f.expected_gap)}` : null].filter(Boolean).join(" · ")}
                tier="unmeasured"
                trailing={<Stale asOf={null} />}
                state="muted"
                href="/setup"
              />
            ))}
          </Rows>
        )}
      </Section>

      <Section title="Checks" aside={<span id="checks">{s ? `${s.checks.length}` : ""}</span>}>
        {(!s || s.checks.length === 0) && (
          <Empty what="No check has run." how="The nightly checks run at 3am Brisbane and write PASS, FAIL or DID_NOT_RUN. A check that did not run is never green." />
        )}
        {s && s.checks.length > 0 && (
          <Rows>
            {s.checks.map((c) => (
              <Row
                key={c.check_key}
                title={<span className="font-mono text-[15px]">{c.check_key}</span>}
                meta={[c.ran_at ? `ran ${dayText(c.ran_at)} ${clock(c.ran_at)} (${ageText(c.ran_at, now)})` : "never ran", detailText(c.detail)].filter(Boolean).join(" · ")}
                trailing={<span className={`badge ${c.verdict === "PASS" ? "badge-ok" : c.verdict === "FAIL" ? "badge-bad" : "badge-muted"}`}>{c.verdict}</span>}
                state={verdictState[c.verdict as keyof typeof verdictState] ?? "muted"}
                href="/feeds#checks"
              />
            ))}
          </Rows>
        )}
      </Section>

      <Section title="Alerts the parser could not read" aside={<span>{s ? `${s.unreadable.length}` : ""}</span>}>
        {(!s || s.unreadable.length === 0) && <Empty what="Every bank alert and tap of the last 7 days was read." how="When a new wording arrives it lands here with its raw text, and the parser learns it." />}
        {s && s.unreadable.length > 0 && (
          <>
            <p className="mb-2 text-[14px] leading-snug text-muted">
              Kept raw, counted as seen with no amount. The parser will learn these wordings; nothing is lost.
            </p>
            <Rows>
              {s.unreadable.map((u, i) => {
                const raw = u.raw ?? u.payload?.raw ?? "";
                const app = u.app ?? u.payload?.app ?? null;
                return (
                  <Row
                    key={u.id ?? i}
                    title={<span className="text-[15px]">{raw || "(no text)"}</span>}
                    meta={[u.kind, app, u.occurred_at ? `${dayText(u.occurred_at)} ${clock(u.occurred_at)}` : null].filter(Boolean).join(" · ")}
                    tier="measured"
                    state="warn"
                    href={`/timeline?day=${u.occurred_at ? dayKeyOf(u.occurred_at) : ""}`}
                  />
                );
              })}
            </Rows>
          </>
        )}
      </Section>

      <Legend />
    </Screen>
  );
}

function dayKeyOf(iso: string): string {
  const d = new Date(new Date(iso).getTime() - 4 * 3600 * 1000);
  return d.toLocaleDateString("en-CA", { timeZone: "Australia/Brisbane" });
}
