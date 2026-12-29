import { Controller } from "@hotwired/stimulus";
import { csrfHeader } from "../lib/csrf";
import { toast } from "../lib/toast";

/**
 * Shows the state of the two images on the Share cards page, and gets a new workout summary.
 *
 * The map-preview controller is on the same element. It changes the image URLs after an edit, and it
 * sends `map-preview:render` at that moment.
 */
export default class extends Controller {
  static targets = ["preview", "image", "subtitle", "rewrite", "compose"];
  static values = { summaryUrl: String };

  /** Reads the state of each image, because one can load before this controller starts. */
  connect() {
    this.imageTargets.forEach((image) => {
      if (image.complete) this.setState(image, image.naturalWidth ? "ready" : "failed");
    });
  }

  /** Stops the summary that is out, thus it does not change a page that is gone. */
  disconnect() {
    this.aborter?.abort();
  }

  /**
   * After an edit, marks each image as in progress, and gives the new settings to the forms that start
   * a social post.
   * @param {CustomEvent} event `detail.query` is the query string of the settings.
   */
  loading({ detail: { query } }) {
    this.imageTargets.forEach((image) => this.setState(image, "loading"));
    // The hidden "0" and the "1" of the switch are both in the query, and the last one is the value.
    const shown = new URLSearchParams(query).getAll("settings[show_map]").at(-1) === "1";
    this.previewTargets.forEach((preview) => preview.toggleAttribute("data-map-off", !shown));
    this.composeTargets.forEach((form) => {
      form.action = `${new URL(form.action).pathname}?${query}`;
    });
  }

  /** @param {Event} event The `load` of an image. */
  loaded(event) {
    this.setState(event.target, "ready");
  }

  /** @param {Event} event The `error` of an image. */
  failed(event) {
    this.setState(event.target, "failed");
  }

  /**
   * Asks for one image again.
   * @param {Event} event The click on the "Try again" button of that image.
   */
  retry(event) {
    const preview = event.target.closest("[data-share-card-target~='preview']");
    const image = this.imageTargets.find((candidate) => preview.contains(candidate));
    this.setState(image, "loading");
    // The same URL starts a new request.
    image.src = image.getAttribute("src");
  }

  /** Puts the two maps back to their first position. Each card-map controller listens for this. */
  resetMaps() {
    this.dispatch("reset");
  }

  /** Puts a new summary from Claude in the subtitle. */
  async rewrite() {
    this.setBusy(true);
    this.aborter = new AbortController();
    try {
      const response = await fetch(this.summaryUrlValue, {
        method: "POST",
        headers: { Accept: "application/json", ...csrfHeader() },
        signal: this.aborter.signal
      });
      const { summary, error } = await response.json();
      if (response.ok) {
        this.subtitleTarget.value = summary;
        // The map-preview controller listens for this, thus the images and the saved settings follow.
        this.subtitleTarget.dispatchEvent(new Event("input", { bubbles: true }));
      } else {
        toast(error, "danger");
      }
    } catch (error) {
      if (error.name !== "AbortError") toast(this.element.dataset.shareCardFailedMessage, "danger");
    } finally {
      this.setBusy(false);
    }
  }

  /** ⚠️ `loading` alone does not stop a second click, thus `disabled` goes with it. */
  setBusy(busy) {
    this.rewriteTarget.loading = busy;
    this.rewriteTarget.disabled = busy;
  }

  setState(image, state) {
    this.previewTargets.find((preview) => preview.contains(image)).dataset.state = state;
  }
}
