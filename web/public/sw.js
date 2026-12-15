/* EchoGuinée — service worker.
 * But : l'application s'ouvre même sans réseau (écrans + ressources), pour enregistrer hors ligne.
 * Les données (contributions) ne passent JAMAIS par ce cache : elles sont dans IndexedDB (lib/outbox.ts)
 * et l'API /api/v1 n'est jamais mise en cache ici (données personnelles, audios protégés).
 */
const VERSION = "eg-v3";
const SHELL = [
  "/", "/accueil", "/enregistrer", "/profil", "/consentement", "/mes-contributions",
  "/jeux", "/images", "/textes", "/quiz", "/defis", "/hors-ligne",
  "/logo-echoguinee.png", "/logo-icon.png", "/icon-192.png",
];

// Met en cache chaque écran ET les fichiers JS/CSS qu'il référence : sans cela, un écran jamais
// ouvert en ligne (ex. « Enregistrer » juste après l'installation) resterait blanc hors connexion.
async function precache() {
  const c = await caches.open(VERSION);
  const assets = new Set();
  await Promise.allSettled(SHELL.map(async (u) => {
    const res = await fetch(new Request(u, { cache: "reload" }));
    if (!res.ok) return;
    await c.put(u, res.clone());
    if (!(res.headers.get("content-type") || "").includes("text/html")) return;
    const html = await res.text();
    for (const m of html.matchAll(/\/_next\/static\/[^"'\s)\\]+/g)) assets.add(m[0]);
  }));
  await Promise.allSettled([...assets].map(async (a) => {
    if (await c.match(a)) return;
    const res = await fetch(a);
    if (res.ok) await c.put(a, res);
  }));
}

self.addEventListener("install", (event) => {
  event.waitUntil(precache());
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== VERSION).map((k) => caches.delete(k)))),
  );
  self.clients.claim();
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  const url = new URL(req.url);
  if (req.method !== "GET" || url.origin !== self.location.origin) return;
  if (url.pathname.startsWith("/api/") || url.pathname.startsWith("/equipe")) return; // jamais en cache

  // Ressources versionnées de Next.js : cache d'abord (elles ne changent jamais à URL égale).
  if (url.pathname.startsWith("/_next/static/") || /\.(png|svg|ico|woff2?)$/.test(url.pathname)) {
    event.respondWith(
      caches.match(req).then((hit) => hit || fetch(req).then((res) => {
        if (res.ok) caches.open(VERSION).then((c) => c.put(req, res.clone()));
        return res;
      })),
    );
    return;
  }

  // Navigation interne Next (charge RSC) : jamais de HTML en réponse. Hors ligne, l'échec réseau
  // fait basculer Next sur une navigation complète, qui est alors servie depuis le cache ci-dessous.
  if (url.searchParams.has("_rsc") || req.headers.get("rsc") === "1") return;

  // Pages : réseau d'abord (toujours la dernière version), cache si pas de réseau.
  if (req.mode === "navigate" || req.headers.get("accept")?.includes("text/html")) {
    event.respondWith(
      fetch(req)
        .then((res) => {
          if (res.ok) {
            const copy = res.clone();
            caches.open(VERSION).then((c) => c.put(req, copy));
          }
          return res;
        })
        .catch(async () => (await caches.match(req, { ignoreSearch: true })) || (await caches.match("/hors-ligne")) || Response.error()),
    );
  }
});
