// The Clean screen: the why line, the day count, the craving an alert points
// at, today's two marks, today's cravings and the record. Every number here is
// self-reported; the day count is derived from self-reported marks.

import { Nav } from "@/components/Nav";
import { Tier } from "@/components/Tier";
import { createClient } from "@/lib/supabase/server";
import { isUuid, markOpened, param, type Params } from "@/lib/opened";
import { CravingCard, MarkRow, type Craving, type Mark } from "./CleanClient";

export const dynamic = "force-dynamic";

export type CleanSummary = {
  day_key: string;
  quit_date: string;
  days_to_quit: number;
  why_line: string;
  days_clean: number;
  today: { weed: boolean | null; vape: boolean | null };
  cravings_today: Craving[];
  record: { logged: number; resolved: number; passed: number };
  craving: (Craving & { resolved_at: string | null }) | null;
};

function clock(iso: string): string {
  return new Date(iso)
    .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
    .replace(/\s/g, "");
}

export default async function Clean({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const cravingId = param(params, "craving");
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));
  const { data, error } = await supabase
    .schema("app")
    .rpc("clean_summary", { p_craving: isUuid(cravingId) ? cravingId : null });
  const s = (data ?? null) as CleanSummary | null;
  const before = s ? s.days_to_quit > 0 : true;
  const unmarked = s ? (["weed", "vape"] as const).filter((k) => s.today[k] === null) : [];

  return (
    <main className="mx-auto max-w-md px-5 pb-24 pt-8">
      <h1 className="text-2xl font-semibold">Clean</h1>
      <p className="mt-1 text-muted">{s ? s.day_key : "Day unknown"} · Brisbane</p>

      <p className="mt-6 text-3xl font-semibold leading-tight">{s?.why_line ?? "Remember your potential. God's watching."}</p>

      <p className="mt-3 text-lg">
        {!s && <span className="text-muted">Day count unknown<Tier tier="unmeasured" /></span>}
        {s && before && (
          <>
            Quit date Tue 15 Dec · {s.days_to_quit} day{s.days_to_quit === 1 ? "" : "s"} away
          </>
        )}
        {s && !before && s.days_clean === 0 && s.today.weed === null && s.today.vape === null && (
          <>
            Not marked yet<Tier tier="unmeasured" />
          </>
        )}
        {s && !before && !(s.days_clean === 0 && s.today.weed === null && s.today.vape === null) && (
          <>
            <span className="text-3xl font-semibold tabular-nums">{s.days_clean}</span> day{s.days_clean === 1 ? "" : "s"} clean
            <Tier tier="self_reported" />
          </>
        )}
      </p>

      {error && <p className="mt-6 text-bad">The ledger could not be read: {error.message}</p>}
      {!error && !s && <p className="mt-6 text-bad">The ledger answered with nothing. Sign out and back in.</p>}

      {s && isUuid(cravingId) && !s.craving && (
        <section className="mt-6 rounded-xl border border-line bg-surface p-4">
          <h2 className="font-medium">Craving not found</h2>
          <p className="mt-1 text-sm text-muted">That alert points at a craving the ledger does not hold.</p>
        </section>
      )}
      {s?.craving && <CravingCard craving={s.craving} time={clock(s.craving.occurred_at)} />}

      {s && (
        <section className="mt-8">
          <h2 className="text-sm font-medium text-muted">Today</h2>
          <ul className="mt-2 flex flex-col gap-3">
            <MarkRow substance="weed" label="Weed" mark={s.today.weed as Mark} dayKey={s.day_key} />
            <MarkRow substance="vape" label="Vape" mark={s.today.vape as Mark} dayKey={s.day_key} />
          </ul>
        </section>
      )}

      {s && (
        <section className="mt-8">
          <h2 className="text-sm font-medium text-muted">
            Cravings today
            <Tier tier="self_reported" />
          </h2>
          {s.cravings_today.length === 0 && <p className="mt-2 text-muted">None logged today.</p>}
          {s.cravings_today.length > 0 && (
            <ul className="mt-2 divide-y divide-line rounded-xl border border-line bg-surface">
              {s.cravings_today.map((c) => (
                <li key={c.id} className="flex items-center justify-between gap-3 px-4 py-3">
                  <span>
                    <span className="tabular-nums">{clock(c.occurred_at)}</span>
                    <span className="text-muted"> · {c.need} · {c.intensity} of 5</span>
                  </span>
                  <Outcome passed={c.passed} id={c.id} />
                </li>
              ))}
            </ul>
          )}
        </section>
      )}

      {s && (
        <section className="mt-8 rounded-xl border border-line bg-surface p-4">
          <h2 className="text-sm font-medium text-muted">Record</h2>
          <p className="mt-1 text-3xl font-semibold tabular-nums">
            {s.record.passed} of {s.record.resolved}
            <span className="text-lg font-normal"> passed</span>
            <Tier tier="self_reported" />
          </p>
          {s.record.logged > s.record.resolved && (
            <p className="mt-1 text-sm text-muted">{s.record.logged - s.record.resolved} still open.</p>
          )}
        </section>
      )}

      <section className="mt-8">
        <h2 className="text-sm font-medium text-muted">Next action</h2>
        <p className="mt-2">
          {!s && "Reload. If this stays red, type stuck: in Claude Code."}
          {s && before && "Nothing to do here until Tuesday 15 December. Hold the Action Button when a craving comes."}
          {s && !before && unmarked.length > 0 && `Mark ${unmarked.join(" and ")} for today before the 9pm check-in.`}
          {s && !before && unmarked.length === 0 && "Today is marked. Hold the Action Button when a craving comes."}
        </p>
      </section>

      <Nav />
    </main>
  );
}

function Outcome({ passed, id }: { passed: boolean | null; id: string }) {
  if (passed === true) return <span className="text-sm font-medium text-ok">Passed</span>;
  if (passed === false) return <span className="text-sm font-medium text-bad">Did not pass</span>;
  return (
    <a href={`/clean?craving=${id}`} className="rounded-lg border border-accent px-3 py-2 text-sm font-medium text-accent">
      Open
    </a>
  );
}
