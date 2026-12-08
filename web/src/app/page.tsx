import Link from "next/link";
import { Nav } from "@/components/Nav";
import { Tier } from "@/components/Tier";
import { createClient } from "@/lib/supabase/server";
import { markOpened, param, type Params } from "@/lib/opened";

export const dynamic = "force-dynamic";

type Summary = {
  day_key: string;
  events_today: number;
  last_event_at: string | null;
  last_kind: string | null;
  days_on_system: number;
  open_craving: { id: string; occurred_at: string; need: string } | null;
  cravings_today: number;
};

const quitDate = "2026-12-15";

export default async function Today({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));
  const { data, error } = await supabase.schema("app").rpc("today_summary");
  const s = (data ?? null) as Summary | null;
  const before = s ? s.day_key < quitDate : true;

  const last = s?.last_event_at
    ? new Date(s.last_event_at).toLocaleString("en-AU", {
        timeZone: "Australia/Brisbane",
        weekday: "short",
        hour: "numeric",
        minute: "2-digit",
      })
    : null;
  const cravingAt = s?.open_craving
    ? new Date(s.open_craving.occurred_at)
        .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
        .replace(/\s/g, "")
    : null;

  return (
    <main className="mx-auto max-w-md px-5 pb-24 pt-8">
      <h1 className="text-2xl font-semibold">Today</h1>
      <p className="mt-1 text-muted">{s ? s.day_key : "Day unknown"} · Brisbane</p>

      <section className="mt-6 rounded-xl border border-line bg-surface p-4">
        <h2 className="text-sm font-medium text-muted">Now</h2>
        {s?.open_craving ? (
          <>
            <p className="mt-2 text-lg">
              Craving at {cravingAt}, {s.open_craving.need}. Did it pass?
            </p>
            <Link
              href={`/clean?craving=${s.open_craving.id}`}
              className="mt-3 block min-h-12 rounded-lg bg-accent px-4 py-3 text-center font-medium text-accent-ink"
            >
              Answer on Clean
            </Link>
          </>
        ) : (
          <>
            <p className="mt-2">
              {before
                ? "Quit date Tuesday 15 December. The craving button is live: hold the Action Button to test it."
                : "Mark today clean, or hold the Action Button when a craving comes."}
            </p>
            <Link href="/clean" className="mt-3 inline-block min-h-11 rounded-lg border border-accent px-4 py-2.5 text-sm font-medium text-accent">
              Open Clean
            </Link>
          </>
        )}
      </section>

      <section className="mt-6 grid grid-cols-2 gap-3">
        <Stat label="Days on the system" value={s ? String(s.days_on_system) : "–"} tier={s ? "measured" : "unmeasured"} />
        <Stat label="Events today" value={s ? String(s.events_today) : "–"} tier={s ? "measured" : "unmeasured"} />
        <Stat label="Cravings today" value={s ? String(s.cravings_today) : "–"} tier={s ? "self_reported" : "unmeasured"} />
      </section>

      <section className="mt-6 rounded-xl border border-line bg-surface p-4">
        <h2 className="text-sm font-medium text-muted">Last thing the ledger heard</h2>
        {error && <p className="mt-2 text-bad">The ledger could not be read: {error.message}</p>}
        {!error && last && (
          <p className="mt-2">
            <span className="font-mono text-sm">{s?.last_kind}</span>
            <span className="text-muted"> · {last}</span>
          </p>
        )}
        {!error && !last && <p className="mt-2 text-muted">Nothing yet. The first line arrives from your phone.</p>}
      </section>

      <section className="mt-8">
        <h2 className="text-sm font-medium text-muted">Next action</h2>
        <p className="mt-2">
          {s?.open_craving
            ? "Answer the open craving above."
            : before
              ? "Finish the Setup screen. Each step is ticked only when the server has seen it."
              : "Mark today on Clean before the 9pm check-in."}
        </p>
      </section>

      <Nav />
    </main>
  );
}

function Stat({ label, value, tier }: { label: string; value: string; tier: "measured" | "self_reported" | "unmeasured" }) {
  return (
    <div className="rounded-xl border border-line bg-surface p-4">
      <div className="text-sm text-muted">{label}</div>
      <div className="mt-1 text-3xl font-semibold tabular-nums">
        {value}
        <Tier tier={tier} />
      </div>
    </div>
  );
}
