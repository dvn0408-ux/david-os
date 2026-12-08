"use client";

// The Setup checklist and the two controls only the phone can press.
// Law 3: it refreshes itself (router.refresh every 20 s while visible), so
// there is no Check again button. A step is proven by the server's evidence
// or it is not proven. Brief 13.1 Setup, bet 2 (push), runbook Part 4.

import { useEffect, useState, useSyncExternalStore } from "react";
import { useRouter } from "next/navigation";
import { Button, Notice, Row, Rows, Section, Stale, ageText, clock, dayText, type TierName } from "@/components/ui";
import { createClient, functionsUrl } from "@/lib/supabase/client";

type StepState = "todo" | "busy" | "done" | "failed";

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

// Browser facts read without an effect: null on the server, the truth once hydrated.
const never = () => () => {};
const isStandalone = () =>
  window.matchMedia("(display-mode: standalone)").matches ||
  (navigator as Navigator & { standalone?: boolean }).standalone === true;
const canPush = () => "serviceWorker" in navigator && "PushManager" in window && "Notification" in window;
const permissionNow = (): NotificationPermission | "unknown" => ("Notification" in window ? Notification.permission : "unknown");

function urlBase64ToUint8Array(base64: string): Uint8Array<ArrayBuffer> {
  const padding = "=".repeat((4 - (base64.length % 4)) % 4);
  const raw = atob((base64 + padding).replace(/-/g, "+").replace(/_/g, "/"));
  const out = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

export function SetupClient({ initial, error, serverNow }: { initial: SetupStatus | null; error: string | null; serverNow: string }) {
  const router = useRouter();
  const installed = useSyncExternalStore(never, isStandalone, () => null);
  const supported = useSyncExternalStore(never, canPush, () => null);
  const permission = useSyncExternalStore(never, permissionNow, () => "unknown" as const);
  const [subscribed, setSubscribed] = useState<StepState>("todo");
  const [canary, setCanary] = useState<StepState>("todo");
  const [detail, setDetail] = useState<string | null>(null);
  const now = new Date(serverNow);
  const steps = buildSteps(initial, now);

  useEffect(() => {
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker
        .register("/sw.js", { scope: "/" })
        .then(async (reg) => {
          const sub = await reg.pushManager.getSubscription();
          if (sub) setSubscribed("done");
        })
        .catch(() => {});
    }
  }, []);

  // Law 3: everything updates itself. The server re-renders the checklist
  // every 20 seconds while this screen is in front.
  useEffect(() => {
    const id = setInterval(() => {
      if (document.visibilityState === "visible") router.refresh();
    }, 20000);
    const onShow = () => {
      if (document.visibilityState === "visible") router.refresh();
    };
    document.addEventListener("visibilitychange", onShow);
    return () => {
      clearInterval(id);
      document.removeEventListener("visibilitychange", onShow);
    };
  }, [router]);

  async function authHeader() {
    const { data } = await createClient().auth.getSession();
    const token = data.session?.access_token;
    if (!token) throw new Error("not signed in");
    return { Authorization: `Bearer ${token}`, "content-type": "application/json" };
  }

  async function turnOnAlerts() {
    setSubscribed("busy");
    setDetail(null);
    try {
      const result = await Notification.requestPermission();
      if (result !== "granted") {
        setSubscribed("failed");
        setDetail("Alerts were not allowed. Settings > Notifications > David OS > Allow Notifications, then try again.");
        return;
      }
      const reg = await navigator.serviceWorker.ready;
      const headers = await authHeader();
      const keyRes = await fetch(`${functionsUrl}/push-subscribe`, { headers });
      if (!keyRes.ok) throw new Error(`key ${keyRes.status}`);
      const { publicKey } = await keyRes.json();
      const sub =
        (await reg.pushManager.getSubscription()) ??
        (await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: urlBase64ToUint8Array(publicKey) }));
      const res = await fetch(`${functionsUrl}/push-subscribe`, {
        method: "POST",
        headers,
        body: JSON.stringify({ subscription: sub.toJSON(), ua: navigator.userAgent, installed }),
      });
      if (!res.ok) throw new Error(`store ${res.status}`);
      setSubscribed("done");
      setDetail("Stored on the server. The Alerts step turns green when the server confirms it.");
      router.refresh();
    } catch (err) {
      setSubscribed("failed");
      setDetail(`Could not finish: ${(err as Error).message}. Try again, or type stuck: in Claude Code.`);
    }
  }

  async function sendCanary() {
    setCanary("busy");
    setDetail(null);
    try {
      const headers = await authHeader();
      const res = await fetch(`${functionsUrl}/push-send`, {
        method: "POST",
        headers,
        body: JSON.stringify({ canary: true }),
      });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(body.error ?? `send ${res.status}`);
      setCanary(body.sent > 0 ? "done" : "failed");
      setDetail(`Sent to ${body.sent} device${body.sent === 1 ? "" : "s"}${body.failed ? `, ${body.failed} failed` : ""}. It should appear within a minute; tapping it is the proof.`);
    } catch (err) {
      setCanary("failed");
      setDetail(`Could not send: ${(err as Error).message}.`);
    }
  }

  const push = initial?.push;

  return (
    <>
      {error && <Notice kind="bad">The ledger could not be read: {error}. The checklist below is what the browser knows, nothing more.</Notice>}
      {initial && initial.owner_set === false && (
        <Notice kind="warn">This sign-in is not the owner the server knows. Alerts and writes go nowhere until that is fixed.</Notice>
      )}

      <Section title="This phone" aside={<span className="text-[12px]">what the browser reports</span>}>
        <Rows>
          <Row
            title="Opened from the Home Screen icon"
            meta={installed === null ? "Checking…" : installed ? "Running as the installed app" : "Open this address in Safari, tap Share, then Add to Home Screen. Then open the app from its icon (runbook 4.1)."}
            state={installed === null ? "muted" : installed ? "ok" : "warn"}
            href="/setup"
          />
          <Row
            title="Alert permission"
            meta={
              supported === false
                ? "This browser cannot receive alerts. Use the installed app from its icon."
                : permission === "denied"
                  ? "Blocked. Settings > Notifications > David OS > Allow Notifications."
                  : permission === "granted"
                    ? subscribed === "done"
                      ? "Allowed and this phone is registered."
                      : "Allowed. Register this phone with the button below."
                    : "Not asked yet. One tap, then Allow."
            }
            state={permission === "denied" || supported === false ? "bad" : permission === "granted" && subscribed === "done" ? "ok" : "warn"}
            href="/setup"
          />
          <Row
            title="Last alert"
            meta={
              push?.last_sent_at
                ? `sent ${dayText(push.last_sent_at)} ${clock(push.last_sent_at)} · ${push.last_delivered ? "delivered" : "delivery not confirmed"}${
                    push.last_opened_at ? ` · tapped ${clock(push.last_opened_at)}` : " · not tapped"
                  }`
                : "None sent yet"
            }
            tier={push?.last_sent_at ? "measured" : "unmeasured"}
            trailing={<Stale asOf={push?.last_sent_at ?? null} now={now} warnAfterMinutes={26 * 60} />}
            state={push?.last_opened_at ? "ok" : push?.last_sent_at ? "warn" : "muted"}
            href="/gate"
          />
        </Rows>
        <div className="mt-3 space-y-2">
          {subscribed !== "done" && supported && installed && permission !== "denied" && (
            <Button onClick={turnOnAlerts} disabled={subscribed === "busy"}>
              {subscribed === "busy" ? "Working…" : "Turn on alerts"}
            </Button>
          )}
          {subscribed === "done" && (
            <Button kind="secondary" onClick={sendCanary} disabled={canary === "busy"}>
              {canary === "busy" ? "Sending…" : canary === "done" ? "Send another test alert" : "Send a test alert"}
            </Button>
          )}
        </div>
        {detail && <Notice kind={subscribed === "failed" || canary === "failed" ? "bad" : "ok"}>{detail}</Notice>}
      </Section>

      <Section title="Proven by the server" aside={<span>{steps.filter((s) => s.state === "proven").length} of {steps.length}</span>}>
        <Rows>
          {steps.map((s) => (
            <Row
              key={s.key}
              title={s.title}
              meta={
                s.state === "proven"
                  ? [s.evidence, s.at ? `${dayText(s.at)} ${clock(s.at)}` : null].filter(Boolean).join(" · ") || "proven"
                  : s.state === "stale"
                    ? [s.evidence ?? (s.at ? `${ageText(s.at, now)} old` : null), s.how ? `Redo: runbook ${s.how}` : null].filter(Boolean).join(" · ")
                    : [s.evidence, s.how ? `Runbook ${s.how}` : null].filter(Boolean).join(" · ") || "Not seen yet"
              }
              tier={s.tier}
              trailing={s.state === "proven" ? "proven" : s.state === "stale" ? "stale" : "waiting"}
              state={s.state === "proven" ? "ok" : s.state === "stale" ? "bad" : "muted"}
              href={s.href}
            />
          ))}
        </Rows>
      </Section>
    </>
  );
}
