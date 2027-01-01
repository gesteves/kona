import { Controller } from "@hotwired/stimulus";

/**
 * Shows the activities of one sport in the list of the Activity cards page. The older activities arrive
 * later, in a frame at the end of the list, and each new row gets the same filter.
 */
export default class extends Controller {
  static targets = ["filter", "row", "empty", "frame"];

  /** Applies the filter to a row that arrives. */
  rowTargetConnected() {
    this.update();
  }

  /** Shows the rows of the sport, and a message when there are none. */
  update() {
    const filter = this.filterTarget.value;
    // Turbo keeps a copy of this page, and the copy has the attributes only.
    this.filterTarget.setAttribute("value", filter);
    this.rowTargets.forEach((row) => {
      row.hidden = filter !== "all" && row.dataset.filter !== filter;
    });
    this.emptyTarget.hidden = this.rowTargets.length === 0 || this.rowTargets.some((row) => !row.hidden);
  }

  /**
   * After the older activities arrive, moves the focus to the first one, because the button that asked
   * for them is gone.
   * @param {Event} event The `turbo:frame-load` of a frame.
   */
  loaded(event) {
    if (event.target === this.frameTarget) return;

    event.target.querySelector("li:not([hidden]) wa-button, form wa-button")?.focus({ preventScroll: true });
  }

  /**
   * Starts the search again, for a search field that the owner cleared.
   * @param {Event} event The `wa-clear` of the field.
   */
  search(event) {
    // The field gets its empty value after this event.
    event.target.updateComplete.then(() => event.target.closest("form").requestSubmit());
  }
}
