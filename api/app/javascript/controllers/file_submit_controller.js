import { Controller } from "@hotwired/stimulus";

/**
 * Submits an upload form at the moment the owner picks the files, and shows that the upload runs.
 */
export default class extends Controller {
  static targets = ["input", "progress"];

  /** Sends the picked files. The answer of the server is a new page. */
  async submit() {
    if (!this.inputTarget.files?.length) return;

    // ⚠️ <wa-file-input> puts its files into the form at its next update, which is after its `change`.
    await this.inputTarget.updateComplete;
    this.element.requestSubmit();
    // ⚠️ After the submit: a disabled control sends no files.
    this.inputTarget.disabled = true;
    this.progressTarget.hidden = false;
  }
}
