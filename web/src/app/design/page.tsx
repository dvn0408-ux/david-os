// The design mockup: every component in every state, light then dark, so
// David can answer kill, keep or exceed per numbered element. Static: no
// ledger reads. Each panel forces its theme with .theme-light / .theme-dark.

import type { ReactNode } from "react";
import { Nav } from "@/components/Nav";
import { Tier, type TierName } from "@/components/Tier";
import {
  Button,
  Empty,
  Legend,
  NextBar,
  Notice,
  Num,
  Row,
  Rows,
  Screen,
  Section,
  Stale,
} from "@/components/ui";

export const metadata = { title: "Design" };

// A fixed clock so the age badges read the same on every render.
const now = new Date("2026-12-09T19:30:00+10:00");
const ago = (minutes: number) => new Date(now.getTime() - minutes * 60000);

const swatches: { name: string; token: string; light: string; dark: string; ratio: string }[] = [
  { name: "background", token: "--background", light: "#fbfaf7", dark: "#141412", ratio: "paper" },
  { name: "surface", token: "--surface", light: "#f3f1eb", dark: "#1e1d1a", ratio: "pressed rows, sheets" },
  { name: "line", token: "--line", light: "#dcd8ce", dark: "#36342e", ratio: "hairline, non-text" },
  { name: "ink", token: "--ink", light: "#1c1b18", dark: "#f1efe8", ratio: "16.5 : 1 light, 16.0 : 1 dark" },
  { name: "muted", token: "--muted", light: "#5b5950", dark: "#b4b0a4", ratio: "6.7 : 1 light, 8.5 : 1 dark" },
  { name: "accent", token: "--accent", light: "#1f5f4a", dark: "#7fcfae", ratio: "7.2 : 1 light, 10.1 : 1 dark" },
  { name: "ok", token: "--ok", light: "#1f6f3f", dark: "#7fcf9a", ratio: "5.9 : 1 light, 9.9 : 1 dark" },
  { name: "warn", token: "--warn", light: "#9a5b00", dark: "#f0b35c", ratio: "5.2 : 1 light, 9.9 : 1 dark" },
  { name: "bad", token: "--bad", light: "#b3261e", dark: "#ff9b94", ratio: "6.3 : 1 light, 9.1 : 1 dark" },
];

const tiers: TierName[] = ["measured", "derived", "self_reported", "estimated", "unmeasured"];

export default function Design() {
  return (
    <Screen
      title="Design"
      subtitle="Every element, every state, light then dark. Answer each number: kill, keep or exceed."
      next={{ label: "Send the answers", href: "/" }}
    >
      <Panel theme="theme-light" label="Light" />
      <Panel theme="theme-dark" label="Dark" />
      <Legend />
    </Screen>
  );
}

function Panel({ theme, label }: { theme: "theme-light" | "theme-dark"; label: string }) {
  const isDark = theme === "theme-dark";
  return (
    <div className={`${theme} -mx-5 mt-2 bg-background px-5 pb-10 pt-5 text-ink`}>
      <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">{label}</p>

      <Element n={1} name="Tokens" note="Warm paper, deep green accent. Ratios are small-text contrast on the background.">
        <ul className="mt-2 grid grid-cols-3 gap-2">
          {swatches.map((s) => (
            <li key={s.name} className="text-[12px] leading-tight">
              <span className="block h-10 rounded-md border border-line" style={{ background: isDark ? s.dark : s.light }} />
              <span className="mt-1 block font-medium">{s.name}</span>
              <span className="block font-mono text-[11px] text-muted">{isDark ? s.dark : s.light}</span>
              <span className="block text-muted">{s.ratio}</span>
            </li>
          ))}
        </ul>
      </Element>

      <Element n={2} name="Type" note="One face, Geist. Display tight, body 17 px, captions 15, 14, 13. Mono for tier marks and kinds.">
        <p className="display mt-2 text-[3.75rem] font-semibold leading-[0.95] tracking-[-0.03em] tabular-nums">14</p>
        <p className="display text-[2.25rem] font-semibold leading-none">Clean</p>
        <p className="display mt-2 text-[2rem] font-semibold leading-none">Today</p>
        <p className="mt-3 text-[17px]">Body, 17 px. Quit date Tuesday 15 December. The craving button is live.</p>
        <p className="mt-1 text-[15px] text-muted">Caption, 15 px muted. Each step is ticked by evidence, not by you.</p>
        <p className="mt-1 font-mono text-[13px] text-muted">mono 13 px · craving.logged · 7:31pm</p>
      </Element>

      <Element n={3} name="Tier marks" note="Five glyphs the eye learns; the word follows. On every number.">
        <div className="mt-2 flex flex-wrap gap-x-5 gap-y-2">
          {tiers.map((t) => (
            <Tier key={t} tier={t} />
          ))}
        </div>
        <Legend />
      </Element>

      <Element n={4} name="Num" note="Three sizes. Opens its ledger lines. Null is the word unmeasured, never 0.">
        <div className="mt-2 grid grid-cols-2 gap-x-4 gap-y-3">
          <Num label="Days clean" value={14} unit="days" tier="self_reported" href="/clean" size="xl" />
          <Num label="Steps" value="8,412" tier="measured" href="/timeline" size="lg" />
          <Num label="Off phone" value="7h 42m" tier="derived" href="/timeline" size="lg" />
          <Num label="Spent today" value="$38.50" tier="measured" href="/money" size="md" />
          <Num label="Month pace" value="62%" tier="estimated" href="/money" size="md" />
          <Num label="Sleep" value={null} tier="measured" href="/timeline" size="lg" />
        </div>
      </Element>

      <Element n={5} name="Row" note="Rows on hairlines, never in cards. A dot for state; the chevron says it opens.">
        <Rows className="mt-1">
          <Row title="Clean today" meta="Weed and nicotine marked at 9:02pm" tier="self_reported" trailing="14 days" state="ok" href="/clean" />
          <Row title="Morning anchor" meta="Alarm stopped 7:31am. No check-in yet." tier="measured" trailing="7:31am" state="warn" href="/" />
          <Row title="Dock alert" meta="Sent 10:15pm, not acted on" tier="measured" state="bad" href="/setup" />
          <Row title="Movement" meta="No steps reported today" tier="unmeasured" state="muted" href="/timeline" />
          <Row title="Timeline" meta="The day replayed, 4am to now" href="/timeline" />
          <Row title="charger.connected" meta="iphone · measured" trailing="10:04pm" tier="measured" href="/timeline" />
        </Rows>
      </Element>

      <Element n={6} name="Section heading" note="Small caps on a hairline, an aside on the right (here a Stale badge).">
        <Section title="Money today" aside={<Stale asOf={ago(14)} now={now} />}>
          <Num value="$38.50" tier="measured" href="/money" size="lg" />
        </Section>
      </Element>

      <Element n={7} name="Stale" note="The age of what you are looking at. Warn past three hours. Never means no feed has reported.">
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <Stale asOf={ago(0.2)} now={now} />
          <Stale asOf={ago(14)} now={now} />
          <Stale asOf={ago(260)} now={now} />
          <Stale asOf={ago(60 * 30)} now={now} />
          <Stale asOf={null} now={now} />
        </div>
      </Element>

      <Element n={8} name="Empty" note="The truth about nothing, and the move that fills it.">
        <Empty what="No notes today." how="Double-tap the back of the phone to speak one." />
        <Empty what="No purchases seen yet." how="Pay with the NAB card and watch it land here." />
      </Element>

      <Element n={9} name="Notice" note="One line the screen must say.">
        <Notice kind="bad">The ledger could not be read: network. Showing the last answer, 14 min old.</Notice>
        <Notice kind="warn">Rules tick is 6 minutes old. Alerts may be late.</Notice>
        <Notice kind="ok">Alert delivered 10:15pm and tapped.</Notice>
      </Element>

      <Element n={10} name="Buttons" note="Primary for the one action, secondary for the alternative, quiet for the rare.">
        <div className="mt-2 space-y-2">
          <Button>Mark today clean</Button>
          <Button kind="secondary">It passed</Button>
          <Button kind="primary" disabled>
            Sending…
          </Button>
          <Button kind="quiet">Not now</Button>
        </div>
      </Element>

      <Element n={11} name="Next action" note="Fixed above the tabs, inside thumb reach. Every screen has one.">
        <NextBar inline next={{ label: "Mark today on Clean", href: "/clean" }} />
      </Element>

      <Element n={12} name="Tabs" note="Five screens, safe-area padded. Timeline and Feeds are reached from Today and Setup.">
        <div className="mt-2 overflow-hidden rounded-xl border border-line">
          <Nav inline />
        </div>
      </Element>

      <Element n={13} name="Today, composed" note="The Now block, three non-negotiables, quick actions in the lower half.">
        <div className="mt-3 border-t-2 border-ink pt-3">
          <p className="text-[13px] font-medium uppercase tracking-[0.08em] text-muted">Now · 7:30pm</p>
          <p className="display mt-2 text-[1.5rem] font-semibold leading-tight">Mark today clean before 9pm.</p>
          <p className="mt-1 text-[15px] text-muted">Weed and nicotine, one tap each. The check-in follows.</p>
        </div>
        <Rows className="mt-4">
          <Row title="Clean" meta="Not marked yet" tier="unmeasured" state="warn" href="/clean" />
          <Row title="Morning anchor" meta="Up 7:31am · energy 4 · normal day" tier="self_reported" trailing="7:31am" state="ok" href="/" />
          <Row title="Movement" meta="8,412 steps · no gym" tier="measured" trailing="8,412" state="ok" href="/timeline" />
        </Rows>
        <div className="mt-5 grid grid-cols-4 gap-2">
          {["Craving", "Note", "Check-in", "Water"].map((q) => (
            <span key={q} className="flex min-h-14 items-center justify-center rounded-xl border border-line text-[14px] font-medium">
              {q}
            </span>
          ))}
        </div>
      </Element>
    </div>
  );
}

function Element({ n, name, note, children }: { n: number; name: string; note: string; children: ReactNode }) {
  return (
    <section className="mt-8 border-t border-line pt-4">
      <h2 className="flex items-baseline gap-2 text-[17px] font-semibold">
        <span className="font-mono text-[13px] text-muted">{String(n).padStart(2, "0")}</span>
        {name}
      </h2>
      <p className="mt-0.5 text-[14px] leading-snug text-muted">{note}</p>
      {children}
    </section>
  );
}
