import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import vm from "node:vm";

const source = await readFile(
  new URL("../../app/views/pwa/service-worker.js", import.meta.url),
  "utf8",
);

function worker(windows = []) {
  const handlers = new Map();
  const shown = [];
  const opened = [];
  const self = {
    location: { origin: "https://sure.example" },
    addEventListener: (name, handler) => handlers.set(name, handler),
    registration: {
      showNotification: async (title, options) => shown.push({ title, options }),
    },
    clients: {
      matchAll: async () => windows,
      openWindow: async (url) => opened.push(url),
    },
  };
  vm.runInNewContext(source, { self, URL });
  return { handlers, shown, opened };
}

async function dispatch(worker, name, event) {
  const handler = worker.handlers.get(name);
  assert.equal(typeof handler, "function", `${name} handler must be registered`);
  let completion;
  handler({ ...event, waitUntil: (promise) => { completion = promise; } });
  assert.equal(typeof completion?.then, "function", `${name} must keep the worker alive`);
  await completion;
}

test("a push visibly displays its generic server-localized message", async () => {
  const state = worker();
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  await dispatch(state, "push", {
    data: { json: () => ({ title: "Sure", body: "A new financial alert is available.", data: { path } }) },
  });
  assert.equal(state.shown.length, 1);
  assert.equal(state.shown[0].title, "Sure");
  assert.equal(state.shown[0].options.body, "A new financial alert is available.");
  assert.equal(state.shown[0].options.data.path, path);
});

test("notification titles respect the server product name", async () => {
  const state = worker();
  await dispatch(state, "push", {
    data: { json: () => ({ title: "Sure Community", body: "A new financial alert is available." }) },
  });
  assert.equal(state.shown[0].title, "Sure Community");
});

test("an empty or malformed push still displays a visible notification", async () => {
  for (const data of [undefined, { json: () => { throw new SyntaxError("bad payload"); } }]) {
    const state = worker();
    await dispatch(state, "push", { data });
    assert.equal(state.shown.length, 1);
    assert.equal(state.shown[0].title, "Sure");
  }
});

test("notification clicks only open the same-origin insights page", async () => {
  for (const path of ["https://evil.example/insights", "//evil.example/insights", "/accounts", "javascript:alert(1)", undefined]) {
    const state = worker();
    let closed = false;
    await dispatch(state, "notificationclick", {
      notification: { data: { path }, close: () => { closed = true; } },
    });
    assert.equal(closed, true);
    assert.equal(state.opened.length, 1);
    const destination = new URL(state.opened[0], "https://sure.example");
    assert.equal(destination.origin, "https://sure.example");
    assert.equal(destination.pathname, "/insights");
    assert.equal(destination.searchParams.get("from"), "push");
  }
});

test("notification clicks retain the valid insight anchor", async () => {
  const state = worker();
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  await dispatch(state, "notificationclick", {
    notification: { data: { path }, close: () => {} },
  });
  assert.equal(new URL(state.opened[0], "https://sure.example").hash,
    "#insight_123e4567-e89b-12d3-a456-426614174000");
});

test("notification clicks navigate and focus the existing insights window", async () => {
  const calls = [];
  const path = "/insights#insight_123e4567-e89b-12d3-a456-426614174000";
  const expected = "https://sure.example/insights?from=push#insight_123e4567-e89b-12d3-a456-426614174000";
  const state = worker([{ url: "https://sure.example/insights", navigate: async (url) => calls.push(url), focus: async () => calls.push("focus") }]);
  await dispatch(state, "notificationclick", { notification: { data: { path }, close() {} } });
  assert.deepEqual(calls, [expected, "focus"]);
  assert.equal(state.opened.length, 0);
});

test("failed existing-window navigation falls back to a new insight window", async () => {
  let focused = false;
  const state = worker([{ url: "https://sure.example/insights", navigate: async () => { throw new Error("Window closed"); }, focus: async () => { focused = true; } }]);
  await dispatch(state, "notificationclick", { notification: { data: { path: "/insights" }, close() {} } });
  assert.equal(focused, false);
  assert.deepEqual(state.opened, ["https://sure.example/insights?from=push"]);
});

test("fingerprinted assets are cached and served cache-first while dynamic routes bypass asset cache", async () => {
  const store = new Map();
  let fetchCalls = 0;
  const handlers = new Map();
  const self = {
    location: { origin: "https://sure.example" },
    addEventListener: (name, handler) => handlers.set(name, handler),
    skipWaiting: () => {},
    clients: { claim: () => Promise.resolve() },
  };
  const caches = {
    open: async (name) => ({
      match: async (req) => store.get(`${name}:${req.url}`),
      put: async (req, res) => store.set(`${name}:${req.url}`, res),
    }),
    match: async () => undefined,
  };
  const fetch = async (req) => {
    fetchCalls += 1;
    return {
      ok: true,
      url: req.url,
      clone() {
        return { ...this };
      },
    };
  };
  vm.runInNewContext(source, { self, URL, caches, fetch });

  const assetReq = { url: "https://sure.example/assets/tailwind-a1b2c3d4.css", method: "GET", mode: "no-cors" };
  let firstResponse;
  handlers.get("fetch")({ request: assetReq, respondWith: (p) => { firstResponse = p; } });
  assert.equal((await firstResponse).ok, true);
  assert.equal(fetchCalls, 1);
  assert.equal(store.has(`assets-v1:${assetReq.url}`), true);

  let secondResponse;
  handlers.get("fetch")({ request: assetReq, respondWith: (p) => { secondResponse = p; } });
  assert.equal((await secondResponse).ok, true);
  assert.equal(fetchCalls, 1);

  let dynamicResponse;
  handlers.get("fetch")({
    request: { url: "https://sure.example/accounts", method: "GET", mode: "cors" },
    respondWith: (p) => { dynamicResponse = p; },
  });
  assert.equal(dynamicResponse, undefined);
});

function swrWorker({ fetchImpl, initialPages = {} } = {}) {
  const store = new Map();
  for (const [url, res] of Object.entries(initialPages)) {
    store.set(`pages-v1:${url}`, res);
  }
  const deletedCaches = [];
  const posted = [];
  const handlers = new Map();
  const self = {
    location: { origin: "https://sure.example" },
    addEventListener: (name, handler) => handlers.set(name, handler),
    skipWaiting: () => {},
    clients: {
      claim: () => Promise.resolve(),
      matchAll: async () => [{ postMessage: (msg) => posted.push(msg) }],
    },
  };
  const caches = {
    open: async (name) => ({
      match: async (req) => store.get(`${name}:${req.url}`),
      put: async (req, res) => store.set(`${name}:${req.url}`, res),
    }),
    match: async (url) => store.get(`v2:${url}`),
    delete: async (name) => {
      deletedCaches.push(name);
      for (const key of [...store.keys()]) {
        if (key.startsWith(`${name}:`)) store.delete(key);
      }
      return true;
    },
    keys: async () => ["old-v1", "pages-v1", "assets-v1", "v2"],
  };
  class FakeRequest {
    constructor(input, init = {}) {
      this.url = typeof input === "string" ? input : input.url;
      this.method = init.method || input.method || "GET";
      this.mode = init.mode || input.mode || "cors";
      this.headers = new Headers(init.headers || input.headers);
    }
  }
  const fetch = fetchImpl || (async (req) => makeHtmlResponse(req.url, "<html>fresh</html>"));
  vm.runInNewContext(source, { self, URL, Headers, Request: FakeRequest, caches, fetch, navigator: { onLine: true } });
  return { handlers, store, deletedCaches, posted };
}

function makeHtmlResponse(url, body, { status = 200, redirected = false, contentType = "text/html; charset=utf-8" } = {}) {
  return {
    ok: status >= 200 && status < 300,
    status,
    redirected,
    url,
    headers: new Headers({ "content-type": contentType }),
    text: async () => body,
    clone() {
      return makeHtmlResponse(url, body, { status, redirected, contentType });
    },
  };
}

test("SWR pages-v1 serves cached HTML immediately, revalidates in background, and notifies clients", async () => {
  const url = "https://sure.example/";
  let fetchCalls = 0;
  let seenRevalidateHeader = null;
  const worker = swrWorker({
    initialPages: { [url]: makeHtmlResponse(url, "<html>stale</html>") },
    fetchImpl: async (req) => {
      fetchCalls += 1;
      seenRevalidateHeader = req.headers.get("X-SWR-Revalidate");
      return makeHtmlResponse(url, "<html>fresh</html>");
    },
  });

  const waits = [];
  let responded;
  worker.handlers.get("fetch")({
    request: { url, method: "GET", mode: "navigate", headers: new Headers({ accept: "text/html" }) },
    respondWith: (p) => { responded = p; },
    waitUntil: (p) => { waits.push(p); },
  });

  const served = await responded;
  assert.equal(await served.text(), "<html>stale</html>");
  await Promise.all(waits);

  assert.equal(fetchCalls, 1);
  assert.equal(seenRevalidateHeader, "1");
  assert.equal(await worker.store.get(`pages-v1:${url}`).text(), "<html>fresh</html>");
  assert.equal(worker.posted.some((m) => m.type === "SWR_STALE" && m.url === url), true);
  assert.equal(worker.posted.some((m) => m.type === "SWR_UPDATED" && m.url === url && m.html === "<html>fresh</html>"), true);
});

test("SWR pages-v1 caches hot authenticated routes on first visit and skips reserved or settings paths", async () => {
  const worker = swrWorker();
  for (const path of ["/", "/transactions", "/reports", "/budgets", "/accounts/123e4567-e89b-12d3-a456-426614174000"]) {
    const url = `https://sure.example${path}`;
    let responded;
    worker.handlers.get("fetch")({
      request: { url, method: "GET", mode: "navigate", headers: new Headers({ accept: "text/html" }) },
      respondWith: (p) => { responded = p; },
      waitUntil: () => {},
    });
    assert.equal((await responded).ok, true);
    assert.equal(worker.store.has(`pages-v1:${url}`), true, `${path} must be cached`);
  }

  for (const path of ["/accounts/new", "/accounts/sidebar", "/settings/preferences"]) {
    const url = `https://sure.example${path}`;
    worker.handlers.get("fetch")({
      request: { url, method: "GET", mode: "navigate", headers: new Headers({ accept: "text/html" }) },
      respondWith: () => {},
      waitUntil: () => {},
    });
    assert.equal(worker.store.has(`pages-v1:${url}`), false, `${path} must not be cached`);
  }
});

test("SWR pages-v1 purges immediately on mutations, logout navigations, and SWR_PURGE messages", async () => {
  const url = "https://sure.example/reports";
  const worker = swrWorker({
    initialPages: { [url]: makeHtmlResponse(url, "<html>cached</html>") },
  });

  await dispatch(worker, "fetch", {
    request: { url: "https://sure.example/transactions", method: "POST", mode: "cors" },
  });
  assert.equal(worker.deletedCaches.includes("pages-v1"), true);
  assert.equal(worker.store.has(`pages-v1:${url}`), false);

  worker.store.set(`pages-v1:${url}`, makeHtmlResponse(url, "<html>cached</html>"));
  worker.deletedCaches.length = 0;
  await dispatch(worker, "fetch", {
    request: { url: "https://sure.example/sessions/new", method: "GET", mode: "navigate" },
  });
  assert.equal(worker.deletedCaches.includes("pages-v1"), true);

  worker.store.set(`pages-v1:${url}`, makeHtmlResponse(url, "<html>cached</html>"));
  worker.deletedCaches.length = 0;
  await dispatch(worker, "message", { data: { type: "SWR_PURGE" } });
  assert.equal(worker.deletedCaches.includes("pages-v1"), true);
});

test("SWR revalidation purges cache on auth redirect or 401 and keeps pages-v1 on activate", async () => {
  const url = "https://sure.example/";
  const worker = swrWorker({
    initialPages: { [url]: makeHtmlResponse(url, "<html>stale</html>") },
    fetchImpl: async () => makeHtmlResponse("https://sure.example/sessions/new", "<html>login</html>", { redirected: true }),
  });

  const waits = [];
  let responded;
  worker.handlers.get("fetch")({
    request: { url, method: "GET", mode: "navigate", headers: new Headers({ accept: "text/html" }) },
    respondWith: (p) => { responded = p; },
    waitUntil: (p) => { waits.push(p); },
  });
  await responded;
  await Promise.all(waits);

  assert.equal(worker.deletedCaches.includes("pages-v1"), true);
  assert.equal(worker.posted.some((m) => m.type === "SWR_PURGED"), true);

  worker.deletedCaches.length = 0;
  await dispatch(worker, "activate", {});
  assert.deepEqual(worker.deletedCaches, ["old-v1"]);
});
