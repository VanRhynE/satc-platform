// Minimal PWA service worker: cache the app shell so the site opens offline / on weak 4G.
const CACHE = 'satc-shell-v1';
const SHELL = ['/index.html', '/manifest.json'];
self.addEventListener('install', (e) => e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL))));
self.addEventListener('activate', (e) => e.waitUntil(caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))));
self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.pathname.startsWith('/app/') || url.pathname.startsWith('/api/')) return; // never cache APIs
  e.respondWith(caches.match(e.request).then((hit) => hit || fetch(e.request)));
});
