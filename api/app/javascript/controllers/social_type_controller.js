import { Controller } from "@hotwired/stimulus";

/** Shows the form of a post or the form of a story. ⚠️ Both stay on the page, thus each keeps its draft. */
export default class extends Controller {
  static targets = ["form"];

  /** @param {Event} event The `change` of the radio group. */
  select({ currentTarget }) {
    this.formTargets.forEach((form) => {
      form.hidden = form.dataset.type !== currentTarget.value;
    });
  }
}
