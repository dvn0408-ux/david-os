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
  const target = new URL(data.url || "/", self.location.origin).href;
  // The tap is recorded as "opened" through the app's own origin, so the
  // session cookie goes with it. A failure here never stops the app opening.
  const record = data.id
    ? fetch("/api/opened", {
        method: "POST",
        credentials: "include",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ id: data.id }),
      }).catch(() => {})
    : Promise.resolve();
  const open = self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((clients) => {
    for (const client of clients) {
      if ("focus" in client) {
        if ("navigate" in client) client.navigate(target);
        return client.focus();
      }
    }
    return self.clients.openWindow(target);
  });
  event.waitUntil(Promise.all([record, open]));
});
