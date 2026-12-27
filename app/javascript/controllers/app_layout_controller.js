import { Controller } from "@hotwired/stimulus";
import { markLayoutAnimating } from "utils/layout_animating";

const SIDEBAR_FRAME_IDS = ["desktop-account-sidebar", "mobile-account-sidebar"];
const NAV_SKELETON_DELAY_MS = 90;

// Connects to data-controller="app-layout"
export default class extends Controller {
  static targets = [
    "leftSidebar",
    "rightSidebar",
    "mobileSidebar",
    "navSkeleton",
    "pageContent",
  ];
  static values = {
    userId: String,
    sidebarVersion: String,
  };
  static classes = [
    "expandedSidebar",
    "collapsedSidebar",
    "expandedTransition",
    "collapsedTransition",
  ];

  connect() {
    this.#skeletonTimer = null;
    this.#syncActiveAccount(window.location.pathname);
    this.#syncSidebarFreshness();
  }

  disconnect() {
    this.#clearNavSkeleton();
  }

  openMobileSidebar() {
    this.mobileSidebarTarget.classList.remove("hidden");
  }

  closeMobileSidebar() {
    this.mobileSidebarTarget.classList.add("hidden");
  }

  toggleLeftSidebar() {
    const isOpen = this.leftSidebarTarget.classList.contains("w-full");
    this.#updateUserPreference("show_sidebar", !isOpen);
    this.#toggleSidebarWidth(this.leftSidebarTarget, isOpen, "left");
  }

  toggleRightSidebar() {
    const isOpen = this.rightSidebarTarget.classList.contains("w-full");
    this.#updateUserPreference("show_ai_sidebar", !isOpen);
    this.#toggleSidebarWidth(this.rightSidebarTarget, isOpen, "right");
  }

  // For actions that send content into the chat sidebar (quick prompts,
  // AI review): make sure it is visible, and never close it.
  openRightSidebar() {
    const isOpen = this.rightSidebarTarget.classList.contains("w-full");
    if (isOpen) return;

    this.#updateUserPreference("show_ai_sidebar", true);
    this.#toggleSidebarWidth(this.rightSidebarTarget, false, "right");
  }

  onVisit(event) {
    if (this.hasMobileSidebarTarget) {
      this.closeMobileSidebar();
    }

    const url = event.detail?.url;
    if (url) {
      try {
        const nextPath = new URL(url, window.location.origin).pathname;
        this.#syncActiveAccount(nextPath);
      } catch {
        // Ignore malformed URLs
      }
    }

    this.#scheduleNavSkeleton();
  }

  onBeforeRender() {
    this.#clearNavSkeleton();
  }

  onRender() {
    this.#clearNavSkeleton();
  }

  onVisitError() {
    this.#clearNavSkeleton();
  }

  onLoad() {
    this.#clearNavSkeleton();
    this.#syncActiveAccount(window.location.pathname);
    this.#syncSidebarFreshness();
  }

  onFrameLoad(event) {
    const frame = event.target;
    if (!SIDEBAR_FRAME_IDS.includes(frame?.id)) return;

    frame.dataset.loadedVersion = this.sidebarVersionValue;
    this.#syncActiveAccount(window.location.pathname);
  }

  #scheduleNavSkeleton() {
    this.#clearNavSkeleton();
    if (!this.hasNavSkeletonTarget || !this.hasPageContentTarget) return;

    this.#skeletonTimer = window.setTimeout(() => {
      this.#skeletonTimer = null;
      if (!this.hasNavSkeletonTarget || !this.hasPageContentTarget) return;

      this.pageContentTarget.classList.add("hidden");
      this.navSkeletonTarget.classList.remove("hidden");
    }, NAV_SKELETON_DELAY_MS);
  }

  #clearNavSkeleton() {
    if (this.#skeletonTimer) {
      window.clearTimeout(this.#skeletonTimer);
      this.#skeletonTimer = null;
    }
    if (this.hasNavSkeletonTarget) {
      this.navSkeletonTarget.classList.add("hidden");
    }
    if (this.hasPageContentTarget) {
      this.pageContentTarget.classList.remove("hidden");
    }
  }

  #syncSidebarFreshness() {
    const version = this.sidebarVersionValue;
    if (!version) return;

    for (const id of SIDEBAR_FRAME_IDS) {
      const frame = document.getElementById(id);
      if (!frame || !frame.dataset.loadedVersion) continue;
      if (frame.dataset.loadedVersion !== version) {
        frame.dataset.loadedVersion = version;
        frame.reload();
      }
    }
  }

  #syncActiveAccount(pathname) {
    const match = pathname?.match(/^\/accounts\/([\w-]+)/);
    const activePath = match ? `/accounts/${match[1]}` : null;

    for (const id of SIDEBAR_FRAME_IDS) {
      const frame = document.getElementById(id);
      if (!frame) continue;

      const links = frame.querySelectorAll('a[href^="/accounts/"]');
      for (const link of links) {
        const isActive =
          activePath !== null && link.getAttribute("href") === activePath;
        link.classList.toggle("bg-container", isActive);
        link.classList.toggle("hover:bg-surface-hover", !isActive);

        if (isActive) {
          link.dataset.activeAccount = "true";
          const details = link.closest("details");
          if (details) details.open = true;
        } else {
          delete link.dataset.activeAccount;
        }
      }
    }
  }

  #toggleSidebarWidth(el, isCurrentlyOpen, side) {
    const expandedClasses =
      side === "left"
        ? [...this.expandedSidebarClasses, "border-r"]
        : [...this.expandedSidebarClasses, "border-l"];
    const collapsedClasses =
      side === "left"
        ? [...this.collapsedSidebarClasses, "border-r-0"]
        : [...this.collapsedSidebarClasses, "border-l-0"];

    markLayoutAnimating(el);

    if (isCurrentlyOpen) {
      el.classList.remove(...expandedClasses);
      el.classList.add(...collapsedClasses);
      el.inert = true;
    } else {
      el.classList.add(...expandedClasses);
      el.classList.remove(...collapsedClasses);
      el.inert = false;
    }
  }

  #updateUserPreference(field, value) {
    fetch(`/users/${this.userIdValue}`, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "X-CSRF-Token": document.querySelector('[name="csrf-token"]').content,
        Accept: "application/json",
      },
      body: new URLSearchParams({
        [`user[${field}]`]: value,
      }).toString(),
    });
  }
}
