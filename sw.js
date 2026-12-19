// GYM Club · guarda la app en el móvil para que abra al instante
const V = 'gymclub-v15';
const SHELL = ['./', './index.html', './manifest.webmanifest', './lib/supabase.js', './lib/three.module.min.js', './lib/OrbitControls.js', './icons/icon-192.png?v=2'];
self.addEventListener('install', e => { e.waitUntil(caches.open(V).then(c => c.addAll(SHELL))); self.skipWaiting(); });
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== V).map(k => caches.delete(k))))); self.clients.claim(); });
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return; // los datos van siempre a Supabase, nunca de la caché
  if (u.pathname.endsWith('/') || u.pathname.endsWith('.html')) {
    e.respondWith(fetch(e.request).then(r => { caches.open(V).then(c => c.put(e.request, r.clone())); return r; }).catch(() => caches.match(e.request)));
  } else e.respondWith(caches.match(e.request).then(r => r || fetch(e.request).then(res => { if (res.ok && u.pathname.includes('/thumbs/')) { const cp = res.clone(); caches.open(V).then(c => c.put(e.request, cp)); } return res; })));
});
