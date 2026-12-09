// The Clean screen: the why line, the day count, the craving an alert points
// at, the unanswered days, tonight's marks, today's cravings and the record.
// The count is app._clean on the server (CLEAN_MODEL.md, 9 December): Day 1
// is the first 4am day after the last use (a quit.started line, or the
// default date until one exists); an unanswered day holds the count; only a
// slip resets it, and the screen then says "Back on since", never a large 0.
// Every number is a Num that opens and carries its tier. ?log=1 opens the
// craving form, ?slip=1 the slip protocol (?date= for a past day).

import { Empty, Legend, Notice, Num, Row, Rows, Screen, Section, dayText, type NextAction } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { isUuid, markOpened, param, type Params } from "@/lib/opened";
import { AskRow, CravingCard, CravingForm, MarkRow, QuitStart, QuitVoid, SlipForm, SlipRow, type Craving, type Mark, type SlipLine } from "./CleanClient";

export const dynamic = "force-dynamic";
export const metadata = { title: "Clean" };

export type Quit = {
  started: boolean;
  source: "ledger" | "default" | "none";
  event_id: string | null;
  written_by: string | null;
  stated_at: string | null;
  last_use_at: string | null;
  day1: string | null;
  // The line the history starts from (the earliest Day 1 of any line not
  // voided): an earlier one is shown with its own "That was wrong".
  first_day1?: string | null;
  first_event_id?: string | null;
  first_written_by?: string | null;
  first_last_use_at?: string | null;
  tier: "self_reported" | "derived";
};

export type CleanSummary = {
  day_key: string;
  why_line: string;
  quit: Quit;
  day1: string | null;
  pre_quit: boolean;
  days_to_quit: number;
  run_start: string | null;
  day: number | null;
  slipped_today: boolean;
  last_slip: SlipLine | null;
  confirmed: number;
  confirmable: number;
  confirmed_total: number;
  slip_days: number;
  longest_run: number;
  open_days: string[];
  slips: SlipLine[];
  ask: { day: string; question: string } | null;
  today: { weed: boolean | null; vape: boolean | null };
  cravings_today: Craving[];
  record: { logged: number; resolved: number; passed: number; pre_quit: number };
  craving: (Craving & { resolved_at: string | null }) | null;
};

function clock(iso: string): string {
  return new Date(iso)
    .toLocaleTimeString("en-AU", { timeZone: "Australia/Brisbane", hour: "numeric", minute: "2-digit" })
    .replace(/\s/g, "")
    .toLowerCase();
}

function isDay(v: string | undefined): v is string {
  return !!v && /^\d{4}-\d{2}-\d{2}$/.test(v);
}

export default async function Clean({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const cravingId = param(params, "craving");
  const logOpen = param(params, "log") === "1";
  const slipOpen = param(params, "slip") === "1";
  const slipSubstance = param(params, "substance");
  const slipDay = param(params, "date");
  const supabase = await createClient();
  await markOpened(supabase, param(params, "opened"));
  const { data, error } = await supabase
    .schema("app")
    .rpc("clean_summary", { p_craving: isUuid(cravingId) ? cravingId : null });
  const s = (data ?? null) as CleanSummary | null;
  const before = s ? s.pre_quit : true;
  const unmarked = s ? (["weed", "vape"] as const).filter((k) => s.today[k] === null) : [];
  const openCraving = s?.craving && s.craving.passed === null ? s.craving : null;
  const backOn = !!s && s.slipped_today && s.last_slip ? s.last_slip : null;

  const next: NextAction | null = logOpen || slipOpen
    ? null
    : !s
      ? { label: "Reload. If this stays red, type stuck: in Claude Code", href: "/clean" }
      : openCraving
        ? { label: "Answer: did it pass?", href: "/clean#craving" }
        : s.open_days.length > 0
          ? { label: `Answer ${s.open_days.length === 1 ? "the open day" : `the ${s.open_days.length} open days`}`, href: "/clean#ask" }
          : !s.quit.started
            ? { label: "When the last one is done, tap Last one done", href: "/clean#quit" }
            : before
              ? { label: "Day 1 starts at 4am. Hold the Action Button if a craving comes", href: "/" }
              : unmarked.length > 0 && !s.slipped_today
                ? { label: "Tonight: mark clean so far", href: "/clean#marks" }
                : { label: "Hold the Action Button when a craving comes", href: "/" };

  return (
    <Screen title="Clean" subtitle={s ? `${s.day_key} · Brisbane` : "Day unknown"} next={next}>
      <p className="display mt-1 text-[1.75rem] font-semibold leading-tight">{s?.why_line ?? "Remember your potential. God's watching."}</p>

      {error && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {!error && !s && <Notice kind="bad">The ledger answered with nothing. Sign out and back in.</Notice>}

      <div className="mt-6 grid grid-cols-2 gap-x-4 gap-y-3">
        {s && backOn ? (
          <Num label="Slip logged" value={`Back on since ${clock(backOn.at)}`} tier="self_reported" href="/clean#slips" size="lg" />
        ) : s && before ? (
          s.day1 ? (
            <Num
              label={s.quit.started ? `Last use ${clock(s.quit.last_use_at!)}` : `Quit date ${dayText(s.day1)}`}
              value={s.quit.started ? "Day 1 at 4am" : s.days_to_quit}
              unit={s.quit.started ? undefined : s.days_to_quit === 1 ? "day away" : "days away"}
              tier={s.quit.tier}
              href="/clean#quit"
              size="xl"
            />
          ) : (
            <Num label="Quit date" value={null} tier="unmeasured" href="/clean#quit" size="xl" />
          )
        ) : (
          <Num label={s?.day1 ? `Since ${dayText(s.run_start ?? s.day1)}` : "Day"} value={s?.day != null ? `Day ${s.day}` : null} tier="derived" href="/clean#ask" size="xl" />
        )}
        <Num
          label="Confirmed"
          value={s && !before ? `${s.confirmed} of ${s.confirmable}` : null}
          unit={s && !before ? (s.confirmable === 0 ? "nothing has ended yet" : "days") : undefined}
          tier="self_reported"
          href="/clean#ask"
          size="lg"
        />
        <Num label="Longest run" value={s && !before ? s.longest_run : null} unit={s?.longest_run === 1 ? "day" : "days"} tier="derived" href="/clean#slips" size="lg" />
        <Num label="Clean days confirmed" value={s && !before ? s.confirmed_total : null} tier="self_reported" href="/clean#ask" size="lg" />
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

      {s && (
        <div id="quit">
          {s.quit.started ? (
            <p className="mt-4 text-[14px] leading-snug text-muted">
              Last use {clock(s.quit.last_use_at!)} {dayText(s.quit.last_use_at!)}, {s.quit.written_by === "claude" ? "told to Claude" : "tapped here"}. Day 1 {s.day1 ? dayText(s.day1) : "unknown"}.
            </p>
          ) : (
            <p className="mt-4 text-[14px] leading-snug text-muted">
              {s.day1 ? `No last use recorded. Until one is, the quit date is ${dayText(s.day1)} (derived).` : "No last use recorded and no quit date set."}
            </p>
          )}
          <QuitStart started={s.quit.started} eventId={s.quit.source === "ledger" ? s.quit.event_id : null} />
          {s.quit.started && s.quit.first_event_id && s.quit.first_last_use_at && s.quit.first_day1 && s.day1 && s.quit.first_day1 < s.day1 && (
            <div className="mt-4 border-l-2 border-line pl-4">
              <p className="text-[14px] leading-snug text-muted">
                History from {dayText(s.quit.first_day1)}: an earlier last use, {clock(s.quit.first_last_use_at)} {dayText(s.quit.first_last_use_at)},{" "}
                {s.quit.first_written_by === "claude" ? "told to Claude" : "tapped here"}. Days and cravings since then count. If it was a test or wrong, void it.
              </p>
              <QuitVoid eventId={s.quit.first_event_id} />
            </div>
          )}
        </div>
      )}

      {logOpen && <CravingForm />}
      {slipOpen && s && <SlipForm dayKey={s.day_key} initialSubstance={slipSubstance} day={isDay(slipDay) ? slipDay : undefined} />}

      {s && isUuid(cravingId) && !s.craving && <Notice kind="warn">That alert points at a craving the ledger does not hold.</Notice>}
      {s?.craving && <CravingCard craving={s.craving} time={clock(s.craving.occurred_at)} />}

      {s && s.open_days.length > 0 && (
        <Section title="Not answered" aside={<span id="ask">{s.open_days.length}</span>}>
          <p className="mb-1 text-[14px] leading-snug text-muted">A day counts as clean once answered after it ends. Unanswered holds the count; only a slip resets it.</p>
          <ul className="rows">
            {s.open_days.slice(0, 14).map((d) => (
              <AskRow key={d} day={d} dayKey={s.day_key} />
            ))}
          </ul>
          {s.open_days.length > 14 && <p className="mt-2 text-[14px] text-muted">{s.open_days.length - 14} older days not shown.</p>}
        </Section>
      )}

      {/* Before Day 1 there is nothing to mark (W09): the quit line above is the action. */}
      {s && !before && (
        <Section title="Tonight so far" aside={<span id="marks" className="text-[12px]">confirmed in the morning</span>}>
          <ul className="rows">
            <MarkRow substance="weed" label="Weed" mark={s.today.weed as Mark} dayKey={s.day_key} slipped={s.slipped_today} />
            <MarkRow substance="vape" label="Nicotine" mark={s.today.vape as Mark} dayKey={s.day_key} slipped={s.slipped_today} />
          </ul>
        </Section>
      )}

      {s && s.slips.length > 0 && (
        <Section title="Slips since Day 1" aside={<span id="slips">{s.slip_days} day{s.slip_days === 1 ? "" : "s"}</span>}>
          <ul className="rows">
            {s.slips.map((x) => (
              <SlipRow key={x.id} slip={x} dayKey={s.day_key} />
            ))}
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
                  title={`${c.need}, ${c.intensity} of 5${c.pre_quit ? " · before Day 1" : ""}`}
                  meta={c.passed === true ? `passed${c.replacement ? ` · ${c.replacement}` : ""}` : c.passed === false ? "did not pass" : "open: did it pass?"}
                  tier="self_reported"
                  trailing={clock(c.occurred_at)}
                  state={c.passed === true ? "ok" : c.passed === false ? "bad" : "warn"}
                  href={`/clean?craving=${c.id}`}
                />
              ))}
            </Rows>
          )}
          {s.record.pre_quit > 0 && (
            <p className="mt-2 text-[14px] leading-snug text-muted">
              {s.record.pre_quit} craving{s.record.pre_quit === 1 ? "" : "s"} before Day 1 kept in the ledger, out of the record.
            </p>
          )}
        </Section>
      )}

      <Legend />
    </Screen>
  );
}
