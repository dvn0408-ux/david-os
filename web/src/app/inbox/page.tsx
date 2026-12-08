// Inbox: captured notes, raw until filed, newest first. ?new=1 opens the
// textarea. The empty state tells the truth and names the gesture that fills
// it (runbook 4.4 step 2: double Back Tap runs DOS Note).

import { Empty, Legend, Notice, Num, Row, Rows, Screen, Section, clock, dayText, type TierName } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";
import { param, type Params } from "@/lib/opened";
import { NoteForm } from "./InboxClient";

export const dynamic = "force-dynamic";
export const metadata = { title: "Inbox" };

type Note = { id: string; occurred_at: string; text: string; via: string | null; tier: TierName };
type Inbox = { notes: Note[]; count_today: number };

const viaWord: Record<string, string> = { back_tap: "Back Tap", action: "Action Button", app: "typed", siri: "Siri" };

export default async function InboxPage({ searchParams }: { searchParams: Promise<Params> }) {
  const params = await searchParams;
  const open = param(params, "new") === "1";
  const supabase = await createClient();
  const { data, error } = await supabase.schema("app").rpc("inbox", { p_limit: 50 });
  const s = (data ?? null) as Inbox | null;
  const missing = !!error && (error.code === "PGRST202" || error.code === "42883");
  const notes = s?.notes ?? [];

  return (
    <Screen
      title="Inbox"
      subtitle={s ? `${s.count_today > 0 ? `${s.count_today} today` : "Nothing today"}. Raw until filed.` : "Notes you spoke or typed, raw until filed."}
      next={open ? null : { label: "Write a note", href: "/inbox?new=1" }}
    >
      {error && !missing && <Notice kind="bad">The ledger could not be read: {error.message}</Notice>}
      {missing && <Notice kind="warn">The inbox view is not on the server yet. Notes still land in the ledger; they will show here once it is.</Notice>}

      {open && (
        <Section title="New note">
          <NoteForm />
        </Section>
      )}

      <Section title="Notes" aside={s && s.count_today > 0 ? <Num value={s.count_today} unit="today" tier="self_reported" href="/inbox#notes" size="md" /> : null}>
        <span id="notes" />
        {notes.length === 0 && (
          <Empty what="No notes yet." how="Double-tap the back of the phone to speak one (Settings > Accessibility > Touch > Back Tap > Double Tap > DOS Note), or type one here." />
        )}
        {notes.length > 0 && (
          <Rows>
            {notes.map((n) => (
              <Row
                key={n.id}
                title={<span className="whitespace-pre-wrap">{n.text}</span>}
                meta={[`${dayText(n.occurred_at)} ${clock(n.occurred_at)}`, n.via ? viaWord[n.via] ?? n.via : null].filter(Boolean).join(" · ")}
                tier={n.tier ?? "self_reported"}
                href={`/timeline?day=${dayKeyOf(n.occurred_at)}`}
              />
            ))}
          </Rows>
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
