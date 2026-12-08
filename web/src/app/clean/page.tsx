// The Clean screen: the why line, the day count, the craving an alert points
// at, today's two marks, today's cravings and the record. Every number is a
// Num that opens; every number here is self-reported (the day count is a run
// of self-reported marks, so it carries that tier). ?log=1 opens the craving
// form, ?slip=1 the slip protocol.

import { Empty, Legend, Notice, Num, Row, Rows, Screen, Section, type NextAction } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { isUuid, markOpened, param, type Params } from "@/lib/opened";
import { CravingCard, CravingForm, MarkRow, SlipForm, type Craving, type Mark } from "./CleanClient";

export const dynamic = "force-dynamic";
export const metadata = { title: "Clean" };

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
    .replace(/\s/g, "")
    .toLowerCase();
}

export default async function Clean({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const cravingId = param(params, "craving");
  const logOpen = param(params, "log") === "1";
  const slipOpen = param(params, "slip") === "1";
  const slipSubstance = param(params, "substance");
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));
  const { data, error } = await supabase
    .schema("app")
    .rpc("clean_summary", { p_craving: isUuid(cravingId) ? cravingId : null });
  const s = (data ?? null) as CleanSummary | null;
  const before = s ? s.days_to_quit > 0 : true;
  const unmarked = s ? (["weed", "vape"] as const).filter((k) => s.today[k] === null) : [];
  const openCraving = s?.craving && s.craving.passed === null ? s.craving : null;
  const nothingMarked = !!s && s.days_clean === 0 && s.today.weed === null && s.today.vape === null;

  const next: NextAction | null = logOpen || slipOpen
    ? null
    : !s
      ? { label: "Reload. If this stays red, type stuck: in Claude Code", href: "/clean" }
      : openCraving
        ? { label: "Answer: did it pass?", href: "/clean#craving" }
        : before
          ? { label: "Test the craving button: hold the Action Button", href: "/setup" }
          : unmarked.length > 0
            ? { label: `Mark ${unmarked.join(" and ")} for today`, href: "/clean#marks" }
            : { label: "Today is marked. Hold the Action Button when a craving comes", href: "/" };

  return (
    <Screen
      title="Clean"
      subtitle={s ? `${s.day_key} · Brisbane` : "Day unknown"}
      next={next}
    >
      <p className="display mt-1 text-[1.75rem] font-semibold leading-tight">{s?.why_line ?? "Remember your potential. God's watching."}</p>

      {error && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {!error && !s && <Notice kind="bad">The ledger answered with nothing. Sign out and back in.</Notice>}

      <div className="mt-6 grid grid-cols-2 gap-x-4 gap-y-3">
        {s && before ? (
          <Num label="Quit date Tue 15 Dec" value={s.days_to_quit} unit={s.days_to_quit === 1 ? "day away" : "days away"} tier="derived" href="/gate" size="xl" />
        ) : (
          <Num
            label="Days clean"
            value={!s || nothingMarked ? null : s.days_clean}
            unit={s && s.days_clean === 1 ? "day" : "days"}
            tier="self_reported"
            href="/clean#marks"
            size="xl"
          />
        )}
        <Num label="Cravings today" value={s ? s.cravings_today.length : null} tier="self_reported" href="/clean#cravings" size="lg" />
        <Num
          label="Record"
          value={s && s.record.resolved > 0 ? `${s.record.passed} of ${s.record.resolved}` : null}
          unit={s && s.record.resolved > 0 ? "passed" : undefined}
          tier="self_reported"
          href="/clean#cravings"
          size="lg"
        />
        {s && s.record.logged > s.record.resolved && (
          <Num label="Still open" value={s.record.logged - s.record.resolved} tier="self_reported" href="/clean#cravings" size="lg" />
        )}
      </div>

      {logOpen && <CravingForm />}
      {slipOpen && s && <SlipForm dayKey={s.day_key} initialSubstance={slipSubstance} />}

      {s && isUuid(cravingId) && !s.craving && (
        <Notice kind="warn">That alert points at a craving the ledger does not hold.</Notice>
      )}
      {s?.craving && <CravingCard craving={s.craving} time={clock(s.craving.occurred_at)} />}

      {s && (
        <Section title="Today's marks" aside={<span id="marks" className="text-[12px]">one tap each</span>}>
          <ul className="rows">
            <MarkRow substance="weed" label="Weed" mark={s.today.weed as Mark} dayKey={s.day_key} />
            <MarkRow substance="vape" label="Vape" mark={s.today.vape as Mark} dayKey={s.day_key} />
          </ul>
        </Section>
      )}

      {s && (
        <Section title="Cravings today" aside={<span id="cravings">{s.cravings_today.length}</span>}>
          {s.cravings_today.length === 0 && <Empty what="None logged today." how="Hold the Action Button when one comes, or tap Craving on Today." />}
          {s.cravings_today.length > 0 && (
            <Rows>
              {s.cravings_today.map((c) => (
                <Row
                  key={c.id}
                  title={`${c.need}, ${c.intensity} of 5`}
                  meta={c.passed === true ? `passed${c.replacement ? ` · ${c.replacement}` : ""}` : c.passed === false ? "did not pass" : "open: did it pass?"}
                  tier="self_reported"
                  trailing={clock(c.occurred_at)}
                  state={c.passed === true ? "ok" : c.passed === false ? "bad" : "warn"}
                  href={`/clean?craving=${c.id}`}
                />
              ))}
            </Rows>
          )}
        </Section>
      )}

      <Legend />
    </Screen>
  );
}
