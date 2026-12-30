import { Controller } from "@hotwired/stimulus";
import { csrfHeader } from "../lib/csrf";
import { toast } from "../lib/toast";

/**
 * Shows one size of the card on the Share cards page and the state of its image, and gets a new workout
 * summary.
 *
 * The map-preview controller is on the same element. It changes the image URLs after an edit, and it
 * sends `map-preview:render` at that moment.
 */
export default class extends Controller {
  static targets = ["preview", "image", "subtitle", "rewrite", "compose", "mapStyle", "formatOnly", "limit", "share", "story"];
  static values = { summaryUrl: String };

  /** Reads the state of each image, because one can load before this controller starts. */
  connect() {
    const canShare = navigator.canShare?.({ files: [new File([], "card.png", { type: "image/png" })] }) ?? false;
    this.shareTargets.forEach((button) => {
      button.hidden = !canShare;
    });
    this.imageTargets.forEach((image) => {
      // The browser did not ask for the image of a hidden card.
      if (image.complete && !image.closest("[hidden]")) this.setState(image, image.naturalWidth ? "ready" : "failed");
    });
  }

  /** Stops the summary that is out, thus it does not change a page that is gone. */
  disconnect() {
    this.aborter?.abort();
  }

  /**
   * After an edit, marks each image as in progress, and gives the new settings to the forms that post
   * the card.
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

  /**
   * Shows the card of the format and the controls that it uses.
   * @param {Event} event The `change` of the format.
   */
  selectFormat(event) {
    const format = event.currentTarget.value;
    const statsOnly = format.startsWith("stats");
    this.previewTargets.forEach((preview) => {
      preview.hidden = preview.dataset.format !== format;
    });
    this.formatOnlyTargets.forEach((details) => {
      details.hidden = !details.dataset.formats.split(" ").includes(format);
    });
    this.limitTargets.forEach((stats) => {
      stats.dataset.choiceLimitUnlimitedValue = statsOnly;
    });
  }

  /**
   * Gives the map the style that goes with the style of the card. The map-preview controller reads the
   * form after a wait, thus it gets the two changes together.
   * @param {Event} event The `change` of the style.
   */
  selectStyle(event) {
    const group = event.currentTarget;
    this.previewTargets.forEach((preview) => {
      preview.dataset.style = group.value;
    });
    if (!this.hasMapStyleTarget) return;

    this.mapStyleTarget.value = group.querySelector(`[value="${group.value}"]`).dataset.mapStyle;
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

  /**
   * Opens the share sheet of the device with the image of one card.
   *
   * ⚠️ The browser permits this only for some seconds after the click. Thus the button is off until the
   * server has the image, and this request is then fast.
   * @param {Event} event The click on the button of that card.
   */
  async share(event) {
    const button = event.currentTarget;
    const preview = button.closest("[data-share-card-target~='preview']");
    const image = this.imageTargets.find((candidate) => preview.contains(candidate));
    button.disabled = true;
    try {
      const response = await fetch(image.src);
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const name = response.headers.get("Content-Disposition")?.match(/filename="([^"]+)"/)?.[1] ?? "card.png";
      await navigator.share({ files: [new File([await response.blob()], name, { type: "image/png" })] });
    } catch (error) {
      // An AbortError is the owner who closes the sheet.
      if (error.name !== "AbortError") toast(this.element.dataset.shareCardShareFailedMessage, "danger");
    } finally {
      button.disabled = preview.dataset.state !== "ready";
    }
  }

  /** Puts each map back to their first position. Each card-map controller listens for this. */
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
    const preview = this.previewTargets.find((candidate) => candidate.contains(image));
    preview.dataset.state = state;
    [...this.shareTargets, ...this.storyTargets].forEach((button) => {
      if (preview.contains(button)) button.disabled = state !== "ready";
    });
  }
}
