const CACHE_VERSION = 'v2';
const ASSET_CACHE = 'assets-v1';
const PAGE_CACHE = 'pages-v1';
const OFFLINE_ASSETS = [
  '/offline.html',
  '/logo-offline.svg'
];
const SWR_REVALIDATE_HEADER = 'X-SWR-Revalidate';
const SWR_STATIC_PATHS = new Set(['/', '/transactions', '/reports', '/budgets']);
const ACCOUNT_RESERVED_SEGMENTS = new Set(['new', 'sidebar', 'sync_all', 'edit']);

function isImmutableAsset(url) {
  return (
    url.origin === self.location.origin &&
    (/^\/assets\/.+-[0-9a-f]{8,}\./i.test(url.pathname) ||
      /^\/(android-chrome-192x192|logo-pwa|logo-pwa-maskable|apple-touch-icon)\.png$/.test(url.pathname))
  );
}

function isSwrPage(url) {
  if (self.__DISABLE_SWR_PAGES__) return false;
  if (url.origin !== self.location.origin) return false;
  if (SWR_STATIC_PATHS.has(url.pathname)) return true;

  const accountMatch = url.pathname.match(/^\/accounts\/([^/]+)$/);
  return Boolean(accountMatch && !ACCOUNT_RESERVED_SEGMENTS.has(accountMatch[1]));
}

function isLogoutOrAuthPath(url) {
  return (
    url.origin === self.location.origin &&
    (/^\/sessions(\/|$)/.test(url.pathname) || /^\/auth\/logout/.test(url.pathname))
  );
}

function isHtmlResponse(response) {
  const contentType = response?.headers?.get?.('content-type') || '';
  return contentType.includes('text/html');
}

function isMutationRequest(request) {
  return ['POST', 'PUT', 'PATCH', 'DELETE'].includes((request.method || 'GET').toUpperCase());
}

function purgePageCache() {
  return caches.delete(PAGE_CACHE);
}

async function notifyClients(message) {
  if (!self.clients?.matchAll) return;
  const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of windows) {
    client.postMessage?.(message);
  }
}

async function revalidatePage(request) {
  const url = request.url;
  try {
    const headers = new Headers(request.headers);
    headers.set(SWR_REVALIDATE_HEADER, '1');
    const networkResponse = await fetch(new Request(request, { headers, cache: 'no-store' }));

    if (
      networkResponse.status === 401 ||
      networkResponse.status === 403 ||
      (networkResponse.redirected && isLogoutOrAuthPath(new URL(networkResponse.url, self.location.origin)))
    ) {
      await purgePageCache();
      await notifyClients({ type: 'SWR_PURGED', url });
      return networkResponse;
    }

    if (networkResponse.ok && !networkResponse.redirected && isHtmlResponse(networkResponse)) {
      const cache = await caches.open(PAGE_CACHE);
      await cache.put(request, networkResponse.clone());
      const html = await networkResponse.clone().text();
      await notifyClients({ type: 'SWR_UPDATED', url, html });
      return networkResponse;
    }

    await notifyClients({ type: 'SWR_REVALIDATED', url, ok: false });
    return networkResponse;
  } catch {
    await notifyClients({ type: 'SWR_REVALIDATED', url, ok: false });
    return null;
  }
}

// Install event - cache the offline page and assets
self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_VERSION).then((cache) => {
      return cache.addAll(OFFLINE_ASSETS);
    })
  );
  // Activate immediately
  self.skipWaiting();
});

// Activate event - clean up old caches
self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((cacheNames) => {
      return Promise.all(
        cacheNames.map((cacheName) => {
          if (cacheName !== CACHE_VERSION && cacheName !== ASSET_CACHE && cacheName !== PAGE_CACHE) {
            return caches.delete(cacheName);
          }
        })
      );
    }).then(() => {
      // Take control of all pages immediately
      return self.clients.claim();
    })
  );
});

self.addEventListener('message', (event) => {
  if (event.data?.type === 'SWR_PURGE') {
    event.waitUntil(purgePageCache());
  }
});

// Fetch event - SWR page cache, immutable assets, offline fallback
self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);

  // Purge cached authenticated pages immediately on any same-origin mutation
  if (url.origin === self.location.origin && isMutationRequest(event.request)) {
    event.waitUntil(purgePageCache());
    return;
  }

  // Purge cached pages on logout / auth navigation
  if (event.request.mode === 'navigate' && isLogoutOrAuthPath(url)) {
    event.waitUntil(purgePageCache());
    return;
  }

  const isRevalidation = event.request.headers?.get?.(SWR_REVALIDATE_HEADER) === '1';
  const wantsHtml =
    event.request.mode === 'navigate' ||
    (event.request.headers?.get?.('accept') || '').includes('text/html');

  // Stale-while-revalidate for authenticated GET HTML pages
  if (event.request.method === 'GET' && !isRevalidation && wantsHtml && isSwrPage(url)) {
    event.respondWith(
      caches.open(PAGE_CACHE).then(async (cache) => {
        const cached = await cache.match(event.request);
        if (cached) {
          const revalidation = revalidatePage(event.request);
          if (typeof event.waitUntil === 'function') event.waitUntil(revalidation);
          notifyClients({ type: 'SWR_STALE', url: event.request.url });
          return cached;
        }

        try {
          const response = await fetch(event.request);
          if (response.ok && !response.redirected && isHtmlResponse(response)) {
            await cache.put(event.request, response.clone());
          } else if (response.redirected && isLogoutOrAuthPath(new URL(response.url, self.location.origin))) {
            await purgePageCache();
          }
          return response;
        } catch (error) {
          if (error.name === 'TypeError' || !navigator.onLine) {
            return caches.match('/offline.html');
          }
          throw error;
        }
      })
    );
    return;
  }

  // Handle remaining navigation requests (page loads)
  if (event.request.mode === 'navigate') {
    event.respondWith(
      fetch(event.request).catch((error) => {
        // Only show offline page for network errors
        if (error.name === 'TypeError' || !navigator.onLine) {
          return caches.match('/offline.html');
        }
        throw error;
      })
    );
  }
  // Handle offline assets (logo, etc.)
  else if (OFFLINE_ASSETS.some(asset => url.pathname === asset)) {
    event.respondWith(
      caches.match(event.request).then((response) => {
        return response || fetch(event.request);
      })
    );
  }
  // Cache-first for fingerprinted assets and static PWA icons
  else if (event.request.method === 'GET' && isImmutableAsset(url)) {
    event.respondWith(
      caches.open(ASSET_CACHE).then((cache) => {
        return cache.match(event.request).then((cached) => {
          if (cached) return cached;

          return fetch(event.request).then((response) => {
            if (response && response.ok) {
              cache.put(event.request, response.clone());
            }
            return response;
          });
        });
      })
    );
  }
});

// Only notification links into the insight feed are accepted. Provider payloads
// never grant an arbitrary URL permission to open or navigate a browser window.
function insightNotificationPath(value) {
  try {
    const url = new URL(value, self.location.origin);
    if (url.origin === self.location.origin && url.pathname === "/insights") {
      const anchor = /^#insight_[0-9a-f-]{36}$/i.test(url.hash) ? url.hash : "";
      return `/insights${anchor}`;
    }
  } catch {
    // A malformed or absent destination returns to the feed.
  }
  return "/insights";
}

self.addEventListener("push", (event) => {
  let payload = {};
  try {
    const data = event.data?.json();
    if (data && typeof data === "object") payload = data;
  } catch {
    // Even an empty or malformed push must display a visible notification.
  }

  event.waitUntil(
    self.registration.showNotification(typeof payload.title === "string" && payload.title ? payload.title : "Sure", {
      body: typeof payload.body === "string" ? payload.body : "",
      icon: "/android-chrome-192x192.png",
      tag: typeof payload.tag === "string" ? payload.tag : "sure-financial-alert",
      data: { path: insightNotificationPath(payload.data?.path) },
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const path = insightNotificationPath(event.notification.data?.path);
  const destination = new URL(path, self.location.origin);
  destination.searchParams.set("from", "push");

  event.waitUntil(
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(async (windows) => {
      for (const client of windows) {
        const url = new URL(client.url);
        if (url.origin === destination.origin && url.pathname === destination.pathname && "focus" in client) {
          if ("navigate" in client) {
            try {
              await client.navigate(destination.href);
            } catch {
              continue;
            }
          }
          return client.focus();
        }
      }
      return self.clients.openWindow(destination.href);
    }),
  );
});
