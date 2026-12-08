"use client";

// The first three proofs: installed, alerts on, a test alert delivered.
// Bet 2 in the brief, section 4.

import { useEffect, useState, useSyncExternalStore } from "react";
import { createClient, functionsUrl } from "@/lib/supabase/client";

type StepState = "todo" | "busy" | "done" | "failed";

export type SetupStatus = {
  phone: { name: string; made_at: string; last_seen_at: string | null; last_heartbeat_at: string | null; events: number; pings: number } | null;
  devices: { name: string; source: string; made_at: string; last_seen_at: string | null; events: number; pings: number }[];
  push: { subscriptions: number; last_sent_at: string | null; last_delivered: boolean | null; last_opened_at: string | null };
};

function brisbane(iso: string | null | undefined): string | null {
  if (!iso) return null;
  return new Date(iso).toLocaleString("en-AU", { timeZone: "Australia/Brisbane", weekday: "short", hour: "numeric", minute: "2-digit" });
}

function withinHours(iso: string | null | undefined, hours: number): boolean {
  return !!iso && Date.now() - new Date(iso).getTime() < hours * 3600 * 1000;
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

export function SetupClient({ initial }: { initial: SetupStatus | null }) {
  const [status, setStatus] = useState<SetupStatus | null>(initial);
  const [checking, setChecking] = useState(false);
  const installed = useSyncExternalStore(never, isStandalone, () => null);
  const supported = useSyncExternalStore(never, canPush, () => null);
  const permission = useSyncExternalStore(never, permissionNow, () => "unknown" as const);
  const [subscribed, setSubscribed] = useState<StepState>("todo");
  const [canary, setCanary] = useState<StepState>("todo");
  const [detail, setDetail] = useState<string | null>(null);

  useEffect(() => {
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.register("/sw.js", { scope: "/" }).then(async (reg) => {
        const sub = await reg.pushManager.getSubscription();
        if (sub) setSubscribed("done");
      }).catch(() => {});
    }
  }, []);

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
      setDetail("Stored on the server.");
    } catch (err) {
      setSubscribed("failed");
      setDetail(`Could not finish: ${(err as Error).message}. Try again, or type stuck: in Claude Code.`);
    }
  }

  async function checkAgain() {
    setChecking(true);
    try {
      const { data } = await createClient().schema("app").rpc("setup_status");
      if (data) setStatus(data as SetupStatus);
    } finally {
      setChecking(false);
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
      setDetail(`Sent to ${body.sent} device${body.sent === 1 ? "" : "s"}${body.failed ? `, ${body.failed} failed` : ""}. It should appear within a minute.`);
    } catch (err) {
      setCanary("failed");
      setDetail(`Could not send: ${(err as Error).message}.`);
    }
  }

  return (
    <ol className="mt-8 flex flex-col gap-4">
      <Step
        n={1}
        title="Installed to the Home Screen"
        state={installed === null ? "busy" : installed ? "done" : "todo"}
        note={installed === false ? "Open this address in Safari, tap Share, then Add to Home Screen. Then open the app from its icon." : "Opened from the icon."}
      />
      <Step
        n={2}
        title="Alerts turned on"
        state={subscribed}
        note={
          supported === false
            ? "This browser cannot receive alerts. Use the installed app from its icon."
            : permission === "denied"
              ? "Alerts are blocked. Settings > Notifications > David OS > Allow Notifications."
              : subscribed === "done"
                ? "This phone is registered for alerts."
                : "One tap, then Allow."
        }
        action={
          subscribed !== "done" && supported && installed ? (
            <button onClick={turnOnAlerts} disabled={subscribed === "busy"} className="rounded-lg bg-accent px-4 py-2.5 text-sm font-medium text-accent-ink disabled:opacity-50">
              {subscribed === "busy" ? "Working…" : "Turn on alerts"}
            </button>
          ) : null
        }
      />
      <Step
        n={3}
        title="A test alert arrived"
        state={canary === "todo" && status?.push.last_opened_at ? "done" : canary}
        note={
          status?.push.last_opened_at
            ? `Tapped ${brisbane(status.push.last_opened_at)}. The tap was recorded.`
            : canary === "done"
              ? "Sent. Tap it when it lands."
              : "Sends one alert to this phone through the real path."
        }
        action={
          subscribed === "done" ? (
            <button onClick={sendCanary} disabled={canary === "busy"} className="rounded-lg border border-accent px-4 py-2.5 text-sm font-medium text-accent disabled:opacity-50">
              {canary === "busy" ? "Sending…" : canary === "done" ? "Send another" : "Send a test alert"}
            </button>
          ) : null
        }
      />
      <Step
        n={4}
        title="The phone is logging"
        state={checking ? "busy" : withinHours(status?.phone?.last_heartbeat_at, 24) ? "done" : "todo"}
        note={
          status?.phone
            ? `${status.phone.name} · last heartbeat ${brisbane(status.phone.last_heartbeat_at) ?? "never"} · ${status.phone.events} event${status.phone.events === 1 ? "" : "s"} in the ledger`
            : "No phone key yet. Run new-device.sh on the Mac, then tap DOS Config on the phone."
        }
        action={
          <button onClick={checkAgain} disabled={checking} className="rounded-lg border border-line px-4 py-2.5 text-sm font-medium text-ink disabled:opacity-50">
            {checking ? "Checking…" : "Check again"}
          </button>
        }
      />
      {detail && <li className="list-none text-sm text-muted">{detail}</li>}
    </ol>
  );
}

function Step({ n, title, state, note, action }: { n: number; title: string; state: StepState; note: string; action?: React.ReactNode }) {
  const mark = state === "done" ? "✓" : state === "failed" ? "!" : state === "busy" ? "…" : String(n);
  const colour = state === "done" ? "border-ok text-ok" : state === "failed" ? "border-bad text-bad" : "border-line text-muted";
  return (
    <li className="flex gap-4 rounded-xl border border-line bg-surface p-4">
      <div aria-hidden className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full border font-mono text-sm ${colour}`}>{mark}</div>
      <div className="flex-1">
        <h2 className="font-medium">{title}</h2>
        <p className="mt-1 text-sm text-muted">{note}</p>
        {action && <div className="mt-3">{action}</div>}
      </div>
    </li>
  );
}
