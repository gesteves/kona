import { Controller } from "@hotwired/stimulus";
import { visit } from "@hotwired/turbo";

/**
 * Gets a list again while a background job still works on one of its rows.
 *
 * The Course maps page, the media uploader, and the Share cards page use it. Mapbox and Contentful
 * each publish asynchronously, and the origin can send nothing to the page. Thus the page asks. It reads a
 * status-only endpoint, and it renders again only when a status changes.
 *
 * A row carries `data-job-status-id` and `data-job-status-state`, and the endpoint answers
 * `{ id: state }`.
 * ⚠️ The in-progress state is the word `processing`, in this file and in each store that feeds
 * it. A row with another word gets no check, and it stays as it is until a reload.
 */
export default class extends Controller {
  static values = { url: String, interval: { type: Number, default: 5000 } };

  connect() {
    this.poll();
  }

  /**
   * Stops the timer and the request that is out. ⚠️ Without the abort, a response that lands
   * after a navigation reads the detached element, finds its rows still in the publish state, and
   * later loads whatever page the owner moved to.
   */
  disconnect() {
    this.stop();
    this.aborter?.abort();
  }

  /** Starts the timer for the next check, or stops if no row is in progress. */
  poll() {
    this.stop();
    if (!this.element.isConnected || !this.pendingIds().length) return;

    this.timer = setTimeout(() => this.check(), this.intervalValue);
  }

  async check() {
    this.aborter?.abort();
    this.aborter = new AbortController();
    try {
      const response = await fetch(this.urlValue, {
        headers: { Accept: "application/json" },
        signal: this.aborter.signal,
      });
      if (!this.element.isConnected) return;
      if (!response.ok) return this.poll();

      const statuses = await response.json();
      if (this.changed(statuses)) {
        this.refresh();
        return;
      }
    } catch {
      // A request that fails needs no message, because the next check tries again.
    }

    this.poll();
  }

  /**
   * Renders the list again.
   *
   * ⚠️ When the list is in a frame, only the frame loads. A full visit would remove the tiles of
   * the media uploader that the owner did not submit yet.
   */
  refresh() {
    const frame = this.element.closest("turbo-frame");

    if (!frame) {
      // It replaces the history entry, thus these reads do not fill the history.
      visit(window.location.href, { action: "replace" });
    } else if (frame.src) {
      frame.reload();
    } else {
      frame.src = window.location.href;
    }
  }

  /** @returns {string[]} The ids of the rows that the server rendered in the in-progress state. */
  pendingIds() {
    return this.rows()
      .filter((row) => row.dataset.jobStatusState === "processing")
      .map((row) => row.dataset.jobStatusId);
  }

  /**
   * @returns {boolean} True if a row that the server rendered in the in-progress state changed.
   *   This includes a row that a person deleted in another tab, which the response does not hold.
   */
  changed(statuses) {
    return this.rows().some((row) => {
      if (row.dataset.jobStatusState !== "processing") return false;
      return statuses[row.dataset.jobStatusId] !== "processing";
    });
  }

  rows() {
    return Array.from(this.element.querySelectorAll("[data-job-status-id]"));
  }

  stop() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }
}
