import { Controller } from "@hotwired/stimulus";

// Coordinates with the service worker's pages-v1 SWR cache:
// marks the document stale ([data-swr-stale="true"]) while revalidating and
// swaps in fresh HTML + CSRF token once the network response arrives.
export default class extends Controller {
  #boundOnMessage = null;

  connect() {
    if (
      !("serviceWorker" in navigator) ||
      document.querySelector('meta[name="swr-cache"]')?.content === "disabled"
    ) {
      return;
    }
    this.#boundOnMessage = (event) => this.#onMessage(event);
    navigator.serviceWorker.addEventListener("message", this.#boundOnMessage);
  }

  disconnect() {
    if (this.#boundOnMessage && "serviceWorker" in navigator) {
      navigator.serviceWorker.removeEventListener("message", this.#boundOnMessage);
      this.#boundOnMessage = null;
    }
    this.clearStale();
  }

  clearStale() {
    delete document.documentElement.dataset.swrStale;
    document.getElementById("main")?.removeAttribute("aria-busy");
  }

  onSubmit(event) {
    const form = event.target;
    if (!(form instanceof HTMLFormElement)) return;
    const action = form.getAttribute("action") || "";
    const methodInput = form.querySelector('input[name="_method"]');
    const method = (methodInput?.value || form.method || "get").toLowerCase();

    if (method !== "get" && navigator.serviceWorker?.controller) {
      navigator.serviceWorker.controller.postMessage({ type: "SWR_PURGE" });
    } else if (/^\/sessions(\/|$)/.test(action) && navigator.serviceWorker?.controller) {
      navigator.serviceWorker.controller.postMessage({ type: "SWR_PURGE" });
    }
  }

  #onMessage(event) {
    const data = event.data;
    if (!data || typeof data !== "object") return;

    if (data.type === "SWR_PURGED") {
      this.clearStale();
      return;
    }

    if (!this.#matchesCurrentUrl(data.url)) return;

    if (data.type === "SWR_STALE") {
      document.documentElement.dataset.swrStale = "true";
      document.getElementById("main")?.setAttribute("aria-busy", "true");
      return;
    }

    if (data.type === "SWR_REVALIDATED" && data.ok === false) {
      this.clearStale();
      return;
    }

    if (data.type === "SWR_UPDATED" && typeof data.html === "string") {
      this.#applyFreshHtml(data.html);
      this.clearStale();
    }
  }

  #matchesCurrentUrl(url) {
    if (!url) return false;
    try {
      const target = new URL(url, window.location.origin);
      return target.origin === window.location.origin &&
        target.pathname === window.location.pathname &&
        target.search === window.location.search;
    } catch {
      return false;
    }
  }

  #applyFreshHtml(html) {
    const doc = new DOMParser().parseFromString(html, "text/html");
    this.#refreshCsrfToken(doc);

    if (document.querySelector("dialog[open]")) return;

    const active = document.activeElement;
    if (active && /^(INPUT|TEXTAREA|SELECT)$/.test(active.tagName) && this.element.contains(active)) {
      return;
    }

    const currentMain = document.getElementById("main");
    const freshMain = doc.getElementById("main");
    if (!currentMain || !freshMain) return;
    if (currentMain.innerHTML === freshMain.innerHTML) return;

    const scrollTop = currentMain.scrollTop;
    currentMain.innerHTML = freshMain.innerHTML;
    currentMain.scrollTop = scrollTop;
    document.dispatchEvent(new CustomEvent("swr:updated", { detail: { url: window.location.href } }));
  }

  #refreshCsrfToken(doc) {
    const freshMeta = doc.querySelector('meta[name="csrf-token"]');
    const freshToken = freshMeta?.content;
    if (!freshToken) return;

    const currentMeta = document.querySelector('meta[name="csrf-token"]');
    if (currentMeta) currentMeta.content = freshToken;

    for (const input of document.querySelectorAll('input[name="authenticity_token"]')) {
      input.value = freshToken;
    }
  }
}
