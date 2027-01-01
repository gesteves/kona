import { Controller } from "@hotwired/stimulus";

/**
 * Does the action of a menu entry on a <wa-dropdown>.
 *
 * The value of an entry is the id of an element: it submits a form, and it opens a dialog. Thus each
 * action is markup from the server, with its own CSRF token, and this file knows none of them.
 */
export default class extends Controller {
  /**
   * @param {CustomEvent} event The `wa-select` event, with the entry in `detail.item`.
   */
  select(event) {
    const target = document.getElementById(event.detail.item.value);
    if (!target) return;

    if (target instanceof HTMLFormElement) {
      target.requestSubmit();
    } else {
      target.open = true;
    }
  }
}
