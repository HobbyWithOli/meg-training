// Service worker: shows reminders sent by the Cloudflare worker.
// Pushes arrive with no payload; the message text is fetched from the worker.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('push', e => {
  e.waitUntil((async () => {
    let msg = { title: "Meg's training", body: 'Time for a quick check-in.', tag: 'meg' };
    try {
      const cfg = await (await caches.open('cfg')).match('cfg');
      if (cfg) {
        const { base, id } = await cfg.json();
        const r = await fetch(`${base}/msg?id=${id}`, { cache: 'no-store' });
        if (r.ok) msg = { ...msg, ...(await r.json()) };
      }
    } catch (err) {}
    await self.registration.showNotification(msg.title, { body: msg.body, tag: msg.tag, icon: 'icon-192.png', badge: 'icon-192.png', data: { url: './' } });
  })());
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    if (all.length) return all[0].focus();
    return self.clients.openWindow('./');
  })());
});
