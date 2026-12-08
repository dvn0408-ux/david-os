// Money: today, this week, this month against pace, the latest purchases with
// their state, watched categories, the as-at time of each feed, NAB's
// available credit. Everything comes from app.money_summary; when that
// function is not on the server yet, every number reads unmeasured.
// Brief 9.1: totals count seen, pending and posted less refunds, never
// reversed, and every total says how much the bank has not yet confirmed.

import { Empty, Legend, Notice, Num, Row, Rows, Screen, Section, Stale, clock, dayText, type TierName } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata = { title: "Money" };

type Total = { spent: number | null; unconfirmed: number | null; tier?: TierName };
type Purchase = {
  id: string;
  at: string;
  merchant: string | null;
  amount: number | null;
  card: string | null;
  state: "seen" | "pending" | "posted" | "reversed" | "refunded" | string;
  confirmed: boolean;
  category: string | null;
  watched: string | boolean | null;
  sources?: string[];
};
type MoneySummary = {
  today: Total;
  week: Total;
  month: Total & { pace_pct: number | null; days_left: number | null };
  latest: Purchase[];
  watched: { category: string; month_total: number }[];
  feeds: { source: string; as_at: string | null }[];
  nab: { available_credit: number | null; tier: TierName };
};

const aud = new Intl.NumberFormat("en-AU", { style: "currency", currency: "AUD" });
function money(v: number | null | undefined): string | null {
  return v === null || v === undefined || Number.isNaN(Number(v)) ? null : aud.format(Number(v));
}

const stateWord: Record<string, string> = {
  seen: "seen",
  pending: "pending",
  posted: "posted",
  reversed: "reversed",
  refunded: "refunded",
};

function rowState(p: Purchase): "ok" | "warn" | "bad" | "muted" {
  if (p.state === "reversed") return "muted";
  if (p.state === "refunded") return "warn";
  if (p.watched) return "bad";
  return p.confirmed ? "ok" : "warn";
}

export default async function Money() {
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("money_summary");
  const s = (data ?? null) as MoneySummary | null;
  // PGRST202: PostgREST cannot find the function. 42883: Postgres cannot. Both mean not deployed yet.
  const missing = !!error && (error.code === "PGRST202" || error.code === "42883");
  const hasPurchase = (s?.latest?.length ?? 0) > 0;
  // The server sums to 0 when it has nothing. Before any sighting or feed has
  // ever reported, that 0 is unmeasured, not a true zero (law 9).
  const everSeen = hasPurchase || (s?.feeds?.some((f) => !!f.as_at) ?? false);
  const spent = (t: Total | undefined) => (everSeen ? (t?.spent ?? null) : null);

  const unconfirmedLine = (t: Total | undefined) =>
    everSeen && t && t.spent !== null && t.unconfirmed !== null && Number(t.unconfirmed) > 0
      ? `${money(t.unconfirmed)} not yet confirmed by the bank`
      : t && t.spent !== null
        ? "all confirmed by the bank"
        : undefined;

  const latestFeed = s?.feeds?.reduce<string | null>((acc, f) => (f.as_at && (!acc || f.as_at > acc) ? f.as_at : acc), null) ?? null;

  return (
    <Screen
      title="Money"
      subtitle={s ? `Spending on every card, as the bank and the phone see it.` : "The ledger holds no money lines yet."}
      next={
        hasPurchase
          ? { label: "Confirm the pay pattern", href: "/money#feeds" }
          : { label: "Pay with the NAB card and watch it land", href: "/money#latest" }
      }
    >
      {error && !missing && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {missing && <Notice kind="warn">Money is not on the server yet. Every number below is unmeasured until the money migration lands.</Notice>}

      <Section title="Spent" aside={<Stale asOf={latestFeed} />}>
        <Num label="Today" value={money(spent(s?.today))} tier="measured" href="/money#latest" size="xl" />
        <div className="mt-3 grid grid-cols-2 gap-x-4 gap-y-2">
          <Num label="This week" value={money(spent(s?.week))} tier="measured" href="/money#latest" size="md" />
          <Num label="This month" value={money(spent(s?.month))} tier="measured" href="/money#latest" size="md" />
          <Num
            label={s?.month?.days_left != null ? `Pace · ${s.month.days_left} days left` : "Pace"}
            value={s?.month?.pace_pct != null ? `${Math.round(Number(s.month.pace_pct))}%` : null}
            tier={s?.month?.pace_pct != null ? "derived" : "unmeasured"}
            href="/money#latest"
            size="md"
          />
        </div>
        <p className="mt-2 text-[14px] leading-snug text-muted">
          {unconfirmedLine(s?.today) ? `Today: ${unconfirmedLine(s?.today)}.` : "Unconfirmed means the phone saw it and the bank feed has not."}
          {s?.month?.pace_pct == null && s ? " Pace needs the month limit (ops.setting money_month_limit)." : ""}
        </p>
      </Section>

      <Section title="NAB available credit">
        <Num value={money(s?.nab?.available_credit ?? null)} tier={s?.nab?.tier ?? "unmeasured"} href="/feeds" size="lg" />
        {s && s.nab?.available_credit == null && (
          <p className="mt-1 text-[14px] leading-snug text-muted">The feed does not carry the credit limit yet. Decision 38: Money shows it once it does.</p>
        )}
      </Section>

      <Section title="Latest purchases" aside={<span id="latest">{s ? `${s.latest.length}` : ""}</span>}>
        {!hasPurchase && <Empty what="No purchases seen yet." how="Pay with the NAB card on the phone. The tap lands here within seconds; the bank confirms it about a day later." />}
        {hasPurchase && (
          <Rows>
            {s!.latest.map((p) => (
              <Row
                key={p.id}
                title={p.merchant ?? "Unknown merchant"}
                trailing={money(p.amount) ?? "unmeasured"}
                tier="measured"
                state={rowState(p)}
                href={`/timeline?day=${dayKeyOf(p.at)}`}
                meta={[
                  `${dayText(p.at)} ${clock(p.at)}`,
                  stateWord[p.state] ?? p.state,
                  p.confirmed ? "confirmed" : "not yet confirmed by the bank",
                  p.card ?? null,
                  p.category ?? "uncategorised",
                  p.watched ? `watched: ${typeof p.watched === "string" ? p.watched : "yes"}` : null,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              />
            ))}
          </Rows>
        )}
      </Section>

      <Section title="Watched this month">
        {(!s || s.watched.length === 0 || !s.watched.some((w) => Number(w.month_total) > 0)) && (
          <Empty what="Nothing on the watch list this month." how="Tobacco and vaping, alcohol, takeaway, games, betting and shopping show here when a purchase matches." />
        )}
        {s && s.watched.length > 0 && (
          <>
            <Rows>
              {s.watched
                .filter((w) => Number(w.month_total) > 0)
                .map((w) => (
                  <Row key={w.category} title={w.category.replace(/_/g, " and ")} trailing={money(w.month_total) ?? "unmeasured"} tier="measured" href="/money#latest" state="warn" />
                ))}
            </Rows>
            {s.watched.some((w) => !(Number(w.month_total) > 0)) && (
              <p className="mt-2 text-[14px] leading-snug text-muted">
                Nothing this month: {s.watched.filter((w) => !(Number(w.month_total) > 0)).map((w) => w.category.replace(/_/g, " and ")).join(", ")}.
              </p>
            )}
          </>
        )}
      </Section>

      <Section title="Feeds, as at" aside={<span id="feeds" />}>
        {(!s || s.feeds.length === 0) && <Empty what="No feed has reported." how="PocketSmith pulls every three hours once the key is set. The phone's taps and bank alerts arrive as you pay." />}
        {s && s.feeds.length > 0 && (
          <Rows>
            {s.feeds.map((f) => (
              <Row
                key={f.source}
                title={f.source}
                meta={f.as_at ? `${dayText(f.as_at)} ${clock(f.as_at)}` : "never"}
                trailing={<Stale asOf={f.as_at} warnAfterMinutes={48 * 60} />}
                href="/feeds"
                state={f.as_at ? "ok" : "muted"}
              />
            ))}
          </Rows>
        )}
      </Section>

      <Legend />
    </Screen>
  );
}

// The 4am day a timestamp belongs to, Brisbane.
function dayKeyOf(iso: string): string {
  const d = new Date(new Date(iso).getTime() - 4 * 3600 * 1000);
  return d.toLocaleDateString("en-CA", { timeZone: "Australia/Brisbane" });
}
