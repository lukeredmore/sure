import { Controller } from "@hotwired/stimulus";

const INSIGHT_HASH_PATTERN =
  /^#insight_([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i;

export default class extends Controller {
  static targets = ["banner", "link"];

  connect() {
    const ios =
      /iPad|iPhone|iPod/.test(navigator.userAgent) ||
      (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    const url = new URL(window.location.href);
    if (!ios || url.searchParams.get("from") !== "push") return;

    const match = url.hash.match(INSIGHT_HASH_PATTERN);
    const deepLink = match
      ? `sureapp://insights/${match[1]}`
      : "sureapp://insights";

    url.searchParams.delete("from");
    window.history.replaceState(
      window.history.state,
      "",
      `${url.pathname}${url.search}${url.hash}`,
    );

    this.linkTarget.href = deepLink;
    this.bannerTarget.classList.remove("hidden");

    try {
      window.location.assign(deepLink);
    } catch {
      // Fallback link remains visible in the banner.
    }
  }

  disconnect() {
    this.bannerTarget.classList.add("hidden");
  }
}
