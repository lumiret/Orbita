// ÓRBITA (Lumiret) — service worker: funciona sin conexión y muestra los avisos.
const CACHE = 'orbita-v169';
const FILES = ['./', './index.html', './manifest.webmanifest', './icons/icon-192.png?v=2', './icons/icon-512.png', './icons/maskable-512.png', './icons/apple-touch-icon.png'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(FILES)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});

// Primero la red (para recibir actualizaciones); si no hay conexión, la copia guardada.
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET') return;
  e.respondWith(
    // La página se comprueba siempre en el servidor: así las novedades llegan al abrir, sin esperar.
    (e.request.mode === 'navigate' ? fetch(e.request.url, { cache: 'no-cache', credentials: 'same-origin' }) : fetch(e.request)).then(r => {
      if (r.ok && new URL(e.request.url).origin === location.origin) {
        const copy = r.clone();
        caches.open(CACHE).then(c => c.put(e.request, copy));
      }
      return r;
    }).catch(() => caches.match(e.request).then(m => m || (e.request.mode === 'navigate' ? caches.match('./index.html') : Response.error())))
  );
});

// Aviso que llega del servidor aunque la app esté cerrada.
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data.json(); } catch (_) {}
  e.waitUntil((async () => {
    await self.registration.showNotification(d.t || 'ÓRBITA', { body: d.b || 'Tienes un mensaje nuevo', icon: 'icons/icon-192.png', badge: 'icons/icon-192.png', vibrate: [250, 120, 250], tag: d.de ? 'msg-' + d.de : 'orbita-' + (d.tipo || 'aviso'), renotify: true, data: { de: d.de || '' } });
    if (d.de) for (const c of await self.clients.matchAll({ type: 'window' })) c.postMessage({ push: d.de });
  })());
});

// Al tocar un aviso, abre la app y, si es un mensaje, su chat.
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const de = (e.notification.data || {}).de || '';
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => {
    for (const c of list) if ('focus' in c) { if (de) c.postMessage({ chat: de }); return c.focus(); }
    return self.clients.openWindow(de ? './?chat=' + encodeURIComponent(de) : './');
  }));
});
