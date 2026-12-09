// The Setup checklist, shared by the server page and the client. No "use
// client" here: the page calls buildSteps on the server, the client re-runs
// it every 20 s.

import { ageText, clock, dayText, type TierName } from "@/components/ui";


export type ServerStep = {
  key: string;
  title: string;
  state: "proven" | "waiting" | "stale";
  evidence: string | null;
  at: string | null;
  how: string | null;
};

export type SetupStatus = {
  phone: { name: string; made_at: string; last_seen_at: string | null; last_heartbeat_at: string | null; events: number; pings: number } | null;
  devices: { name: string; source: string; made_at: string; last_seen_at: string | null; events: number; pings: number }[];
  push: { subscriptions: number; last_sent_at: string | null; last_delivered: boolean | null; last_opened_at: string | null };
  rules_last_tick?: string | null;
  owner_set?: boolean | null;
  steps?: ServerStep[];
};

export type Step = ServerStep & { href: string; tier: TierName };

function withinMinutes(iso: string | null | undefined, minutes: number, now: Date): boolean {
  return !!iso && now.getTime() - new Date(iso).getTime() < minutes * 60 * 1000;
}

function dayKeyOf(iso: string): string {
  const d = new Date(new Date(iso).getTime() - 4 * 3600 * 1000);
  return d.toLocaleDateString("en-CA", { timeZone: "Australia/Brisbane" });
}

// The checklist. The server's `steps` when it has them (migration screens);
// until then the same shape is built from the keys the server gives today, so
// nothing is ever ticked that the ledger has not seen.
export function buildSteps(status: SetupStatus | null, now: Date): Step[] {
  const decorate = (s: ServerStep): Step => ({
    ...s,
    tier: s.state === "proven" ? "measured" : "unmeasured",
    href: s.state === "proven" && s.at ? `/timeline?day=${dayKeyOf(s.at)}` : "/feeds",
  });

  if (status?.steps && Array.isArray(status.steps) && status.steps.length > 0) {
    const steps = status.steps.map(decorate);
    // The two rows the contract names must be there even if the server forgot them.
    if (!steps.some((s) => /tick|rules/i.test(s.key))) steps.push(decorate(tickStep(status, now)));
    if (!steps.some((s) => /check/i.test(s.key))) steps.push(decorate(checksStep()));
    return steps;
  }

  const hb = status?.phone?.last_heartbeat_at ?? null;
  const subs = status?.push?.subscriptions ?? 0;
  const lastSent = status?.push?.last_sent_at ?? null;
  const fallback: ServerStep[] = [
    {
      key: "signed_in",
      title: "App installed and signed in",
      state: status ? "proven" : "waiting",
      evidence: status ? "This session answered as you" : null,
      at: null,
      how: "4.1",
    },
    {
      key: "alerts",
      title: "Alerts turned on",
      state: subs > 0 ? "proven" : "waiting",
      evidence: subs > 0 ? `${subs} live subscription${subs === 1 ? "" : "s"}${status?.push?.last_delivered ? ", last alert delivered" : lastSent ? ", last alert not confirmed delivered" : ""}` : null,
      at: lastSent,
      how: "4.2",
    },
    {
      key: "phone_key",
      title: "The phone's key",
      state: status?.phone ? "proven" : "waiting",
      evidence: status?.phone ? `${status.phone.name} active, ${status.phone.events} events` : null,
      at: status?.phone?.made_at ?? null,
      how: "4.3 step 2",
    },
    {
      key: "heartbeat",
      title: "Heartbeat (DOS Config)",
      state: withinMinutes(hb, 24 * 60, now) ? "proven" : hb ? "stale" : "waiting",
      evidence: hb ? `last heartbeat ${dayText(hb)} ${clock(hb)}` : null,
      at: hb,
      how: "4.3 step 5",
    },
    {
      key: "craving",
      title: "DOS Craving on the Action Button",
      state: "waiting",
      evidence: null,
      at: null,
      how: "4.4 step 1, then the craving test in 4.3",
    },
    {
      key: "charger",
      title: "Charger automations (DOS Docked, DOS Undocked)",
      state: "waiting",
      evidence: null,
      at: null,
      how: "4.3 step 7",
    },
    tickStep(status, now),
    checksStep(),
  ];
  return fallback.map(decorate);
}

function tickStep(status: SetupStatus | null, now: Date): ServerStep {
  const tick = status?.rules_last_tick ?? null;
  const fresh = withinMinutes(tick, 3, now);
  return {
    key: "rules_tick",
    title: "Rules tick every minute",
    state: fresh ? "proven" : tick ? "stale" : "waiting",
    evidence: tick ? `last tick ${clock(tick)}${fresh ? "" : `, ${ageText(tick, now)}`}` : "the cron has never run",
    at: tick,
    how: "Claude Code: ops.call_rules and the rules-every-minute cron",
  };
}

function checksStep(): ServerStep {
  return {
    key: "nightly_checks",
    title: "Nightly checks",
    state: "waiting",
    evidence: null,
    at: null,
    how: "Run at 3am Brisbane once the checks migration is live; the first verdict shows on Feeds",
  };
}
