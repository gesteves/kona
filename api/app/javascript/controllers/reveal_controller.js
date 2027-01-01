import { Controller } from "@hotwired/stimulus";

/** Shows a form in the place of the button that opens it. */
export default class extends Controller {
  static targets = ["open", "content"];

  /** Shows the form and moves the focus to its first field. */
  async open() {
    this.openTarget.hidden = true;
    this.contentTarget.hidden = false;

    const field = this.contentTarget.querySelector("wa-input");
    await field?.updateComplete;
    field?.focus();
  }

  /** Hides the form and gives the focus back. */
  close() {
    this.contentTarget.hidden = true;
    this.openTarget.hidden = false;
    this.openTarget.focus();
  }
}
