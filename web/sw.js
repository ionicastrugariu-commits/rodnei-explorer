// Salvează toată aplicația, inclusiv harta, ca să pornească fără internet.
// Lista de fișiere este completată de tools/build_web.py: { cale: [hash, octeți] }.
const FILES = {};
const CACHE = 'rodnei';

// Cheia conține hash-ul, deci versiuni diferite nu se amestecă, iar fișierele
// neschimbate (harta) nu se descarcă din nou la o actualizare.
const keyOf = (path) => new URL(`${path}?v=${FILES[path][0]}`, self.registration.scope).href;

async function report(message) {
  for (const client of await self.clients.matchAll({ includeUncontrolled: true })) {
    client.postMessage(message);
  }
}

let filling = null;

// Descarcă doar ce lipsește; o descărcare întreruptă continuă de unde a rămas.
function fill() {
  filling ??= download().finally(() => { filling = null; });
  return filling;
}

async function download() {
  const cache = await caches.open(CACHE);
  const have = new Set((await cache.keys()).map((r) => r.url));
  const missing = Object.keys(FILES).filter((path) => !have.has(keyOf(path)));
  const total = Object.values(FILES).reduce((sum, [, size]) => sum + size, 0);
  let done = total - missing.reduce((sum, path) => sum + FILES[path][1], 0);
  if (missing.length > 0) report({ progress: done / total });
  for (const path of missing) {
    const response = await fetch(new URL(path, self.registration.scope), { cache: 'no-cache' });
    if (!response.ok) throw new Error(`${path}: ${response.status}`);
    const chunks = [];
    const reader = response.body.getReader();
    let last = done;
    for (;;) {
      const { done: end, value } = await reader.read();
      if (end) break;
      chunks.push(value);
      done += value.length;
      if (done - last > 300000) {
        last = done;
        report({ progress: Math.min(done / total, 1) });
      }
    }
    const blob = new Blob(chunks);
    if (blob.size !== FILES[path][1]) throw new Error(`${path}: dimensiune greșită`);
    await cache.put(keyOf(path), new Response(blob, {
      headers: { 'Content-Type': response.headers.get('Content-Type') ?? 'application/octet-stream' },
    }));
  }
}

self.addEventListener('install', (event) => {
  event.waitUntil(fill().catch(async (error) => {
    // La o actualizare eșuată rămâne activă versiunea veche, deci nu alarmăm.
    if (!self.registration.active) await report({ ok: false });
    throw error;
  }));
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const wanted = new Set(Object.keys(FILES).map(keyOf));
    const cache = await caches.open(CACHE);
    for (const request of await cache.keys()) {
      if (!wanted.has(request.url)) await cache.delete(request);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  if (event.data !== 'verifica') return;
  event.waitUntil(fill().then(() => report({ ok: true }), () => report({ ok: false })));
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || !url.href.startsWith(self.registration.scope)) return;
  const path = decodeURIComponent(url.href.slice(self.registration.scope.length).split(/[?#]/)[0]);
  const file = path === '' ? 'index.html' : path;
  if (!(file in FILES)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    return (await cache.match(keyOf(file))) ?? fetch(event.request);
  })());
});
