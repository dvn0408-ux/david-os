// David OS service worker: shows every push as a notification (iOS revokes
// permission otherwise) and opens the app at the alert's screen on tap.

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let data = {};
  try { data = event.data ? event.data.json() : {}; } catch { data = { body: event.data ? event.data.text() : "" }; }
  const title = data.title || "David OS";
  const options = {
    body: data.body || "",
    data: { url: data.url || "/", id: data.id || null },
    tag: data.id || undefined,
    icon: "/icons/icon-192.png",
    badge: "/icons/badge-96.png",
  };
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const data = event.notification.data || {};
  event.waitUntil(openFromTap(data));
});

// The tap is recorded as "opened" through the app's own origin, so the
// session cookie goes with it. When that fails the page records it instead,
// from ?opened=<id>. A failure here never stops the app opening.
async function openFromTap(data) {
  const url = new URL(data.url || "/", self.location.origin);
  if (data.id) {
    let ok = false;
    try {
      const res = await fetch("/api/opened", {
        method: "POST",
        credentials: "include",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ id: data.id }),
        signal: AbortSignal.timeout(2000),
      });
      ok = res.ok && !res.redirected;
    } catch {
      ok = false;
    }
    if (!ok) url.searchParams.set("opened", data.id);
  }
  const target = url.href;
  const clients = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
  for (const client of clients) {
    if ("focus" in client) {
      if ("navigate" in client) {
        try {
          await client.navigate(target);
        } catch {
          return self.clients.openWindow(target);
        }
      }
      return client.focus();
    }
  }
  return self.clients.openWindow(target);
}
