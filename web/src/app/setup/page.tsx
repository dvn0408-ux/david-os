// Setup: every phone step from the runbook, proven by the server's evidence
// or not at all. The server's `steps` is the single checklist; the browser
// block above it holds the two controls that only the phone can press (turn
// on alerts, send a test alert) and says only what the browser itself
// reports. Feeds and the Gate are reached from here.

import { Legend, Row, Rows, Screen, Section, clock, dayText } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { SetupClient } from "./SetupClient";
import { buildSteps, type SetupStatus } from "./steps";

export const dynamic = "force-dynamic";
export const metadata = { title: "Setup" };

export default async function Setup() {
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("setup_status");
  const status = (data ?? null) as SetupStatus | null;
  const now = new Date();
  const steps = buildSteps(status, now);
  const proven = steps.filter((s) => s.state === "proven").length;
  const firstStale = steps.find((s) => s.state === "stale");
  const firstWaiting = steps.find((s) => s.state === "waiting");
  const next = firstStale
    ? { label: `Fix: ${firstStale.title}`, href: "/feeds" }
    : firstWaiting
      ? { label: `Next: ${firstWaiting.title}`, href: firstWaiting.href }
      : { label: "Every step proven. Open the gate", href: "/gate" };
  const tick = status?.rules_last_tick ?? null;

  return (
    <Screen
      title="Setup"
      subtitle={`Each step is ticked by evidence, not by you. ${proven} of ${steps.length} proven${
        tick ? ` · rules ticked ${clock(tick)}` : ""
      }.`}
      next={next}
    >
      <SetupClient initial={status} error={error ? error.message : null} serverNow={now.toISOString()} />

      <Section title="Also here">
        <Rows>
          <Row title="Feeds" meta="Every kind with its last-seen time, the checks, unreadable alerts" href="/feeds" />
          <Row title="Gate" meta="Sunday 13 December, 6pm: the four quit-day proofs" href="/gate" />
          <Row
            title="Devices"
            meta={
              status?.devices?.length
                ? status.devices.map((d) => `${d.name} (${d.source}, ${d.events} events${d.last_seen_at ? `, last ${dayText(d.last_seen_at)} ${clock(d.last_seen_at)}` : ""})`).join(" · ")
                : "No device key yet"
            }
            tier={status?.devices?.length ? "measured" : "unmeasured"}
            href="/feeds"
          />
        </Rows>
      </Section>

      <Legend />

      <form action="/signout" method="post" className="mt-10">
        <button type="submit" className="min-h-11 text-[15px] text-muted underline-offset-4 hover:underline">
          Sign out
        </button>
      </form>
    </Screen>
  );
}
