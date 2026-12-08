import { Nav } from "@/components/Nav";
import { Tier } from "@/components/Tier";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

type Summary = {
  day_key: string;
  events_today: number;
  last_event_at: string | null;
  last_kind: string | null;
  days_on_system: number;
};

export default async function Today() {
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("today_summary");
  const s = (data ?? null) as Summary | null;

  const last = s?.last_event_at
    ? new Date(s.last_event_at).toLocaleString("en-AU", {
        timeZone: "Australia/Brisbane",
        weekday: "short",
        hour: "numeric",
        minute: "2-digit",
      })
    : null;

  return (
    <main className="mx-auto max-w-md px-5 pb-24 pt-8">
      <h1 className="text-2xl font-semibold">Today</h1>
      <p className="mt-1 text-muted">{s ? s.day_key : "Day unknown"} · Brisbane</p>

      <section className="mt-8 grid grid-cols-2 gap-3">
        <Stat label="Days on the system" value={s ? String(s.days_on_system) : "–"} tier={s ? "measured" : "unmeasured"} />
        <Stat label="Events today" value={s ? String(s.events_today) : "–"} tier={s ? "measured" : "unmeasured"} />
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
        <p className="mt-2">Finish the Setup screen. Each step is ticked only when the server has seen it.</p>
      </section>

      <Nav />
    </main>
  );
}

function Stat({ label, value, tier }: { label: string; value: string; tier: "measured" | "unmeasured" }) {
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
