import { Controller } from "@hotwired/stimulus";

// ⚠️ It must be the same as the `mobile-breakpoint` attribute in layouts/admin.html.erb.
const PHONE = "(width < 768px)";

/**
 * The layout of the card editor on a phone: the tab of the formats, and the card in its full size.
 * _card-editor.scss does the rest.
 */
export default class extends Controller {
  static targets = ["tabs", "formatTab", "open", "done"];

  connect() {
    this.phone = window.matchMedia(PHONE);
    this.layout = this.layout.bind(this);
    this.phone.addEventListener("change", this.layout);
    this.layout();
    if (this.phone.matches) this.tabsTarget.active = "format";
  }

  disconnect() {
    this.phone.removeEventListener("change", this.layout);
  }

  /**
   * Opens the tab of the formats on a phone only. A wide window has the formats above the card.
   * ⚠️ The arrow keys go to a hidden tab, but not to a disabled one.
   */
  layout() {
    const phone = this.phone.matches;
    this.element.removeAttribute("data-full");
    this.formatTabTarget.disabled = !phone;
    if (!phone && this.tabsTarget.active === "format") this.tabsTarget.active = "stats";
  }

  /** Shows the card in its full size, where the owner can move the map. */
  open() {
    this.element.toggleAttribute("data-full", true);
    this.doneTarget.focus();
  }

  /** Goes back to the settings. */
  close() {
    if (!this.element.hasAttribute("data-full")) return;

    this.element.removeAttribute("data-full");
    this.openTarget.focus();
  }
}
