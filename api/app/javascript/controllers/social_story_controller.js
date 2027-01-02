import { Controller } from "@hotwired/stimulus";
import { i18nTable, t } from "../lib/i18n";
import { PictureTiles } from "../lib/picture_tiles";
import { ScheduleFields } from "../lib/schedule_fields";
import { toast } from "../lib/toast";

const PHOTO = "[data-social-story-target='photo']";

/**
 * The Story form of the Social page: it uploads the photos, keeps their order, and asks before it posts.
 * `story-frame` is the controller of the frame of one photo.
 */
export default class extends Controller {
  static targets = [
    "fileInput", "photos", "photo", "comment", "template", "submit", "label", "summary", "count", "dialog", "dialogText",
    "schedule", "scheduleFields", "date", "time", "timeZone",
  ];
  static values = { uploadUrl: String, max: Number, account: String };

  connect() {
    this.words = i18nTable(this.element);
    this.confirmed = false;
    this.submitTarget.loading = false;
    this.fields = new ScheduleFields(this, this.words);
    this.pictures = new PictureTiles({
      element: this.element,
      name: "photo",
      selector: PHOTO,
      uploadingClass: "story-photo--uploading",
      field: "photo",
      words: this.words,
      url: () => this.uploadUrlValue,
      template: () => this.templateTarget,
      container: () => this.photosTarget,
      tiles: () => this.photoTargets,
      changed: () => this.validate(),
    });

    // ⚠️ A Web Awesome control has no `value` and no `checked` before the browser upgrades it.
    Promise.all(
      ["wa-radio-group", "wa-date-input", "wa-time-input", "wa-file-input", "wa-textarea"].map((tag) => customElements.whenDefined(tag))
    ).then(() => {
      if (!this.element.isConnected) return;
      this.pictures.dropUnfinished();
      this.toggleSchedule();
    });
  }

  disconnect() {
    this.pictures.stop();
  }

  toggleSchedule() {
    this.fields.toggle();
    this.validate();
  }

  /** Writes the label and the two counts, and turns the submit and the picker on or off. */
  validate() {
    const photos = this.photoTargets;
    const count = photos.length;
    this.fileInputTarget.disabled = count >= this.maxValue;
    this.fileInputTarget.hidden = count >= this.maxValue;
    this.countTarget.textContent = t(this.words, "count", { count, limit: this.maxValue });
    this.summaryTarget.textContent = this.summary;
    this.labelTarget.textContent = this.fields.label;
    this.submitTarget.disabled = count === 0 || this.pictures.uploading || this.fields.incomplete;
  }

  /** @returns {string} How many stories and comments go out. ⚠️ Each form is a complete sentence. */
  get summary() {
    const count = this.photoTargets.length;
    const comments = this.commentTargets.filter((field) => field.value?.trim()).length;
    const key = count === 0 ? "summary_empty" : ["summary", "summary_comment"][comments] ?? "summary_comments";
    return t(this.words, key, { count, comments });
  }

  /** Uploads each file that the owner picked, up to the free places. */
  filesPicked() {
    const files = [...(this.fileInputTarget.files ?? [])];
    if (files.length === 0) return;

    // ⚠️ It empties the input. The component would otherwise draw a file list of its own.
    this.fileInputTarget.files = [];
    const room = Math.max(0, this.maxValue - this.photoTargets.length);
    if (files.length > room) toast(t(this.words, "too_many_photos", { limit: this.maxValue }), "warning");
    files.slice(0, room).forEach((file) => this.pictures.upload(file));
  }

  remove(event) {
    const photo = event.target.closest(PHOTO);
    const index = this.photoTargets.indexOf(photo);
    this.pictures.drop(photo);
    this.validate();

    // ⚠️ The focused control is gone, and the next Tab would go to the top of the page.
    const next = this.photoTargets[Math.min(index, this.photoTargets.length - 1)];
    (next?.querySelector(".story-photo__remove") ?? this.fileInputTarget).focus();
  }

  dragStart(event) {
    this.dragged = event.target.closest(PHOTO);
    event.dataTransfer.effectAllowed = "move";
    // ⚠️ Firefox starts no drag with no data on the transfer.
    event.dataTransfer.setData("text/plain", "");
    this.dragged.classList.add("story-photo--dragging");
  }

  /** Moves the photo to the place of the one below the pointer. The order of the tiles is the order of the stories. */
  dragOver(event) {
    if (!this.dragged) return;

    // ⚠️ Without this the browser refuses the drop.
    event.preventDefault();
    const over = event.target.closest(PHOTO);
    if (!over || over === this.dragged) return;

    // ⚠️ It waits until the pointer is past the middle, or two tiles of different sizes change places again
    // and again.
    const box = over.getBoundingClientRect();
    const photos = this.photoTargets;
    const forward = photos.indexOf(this.dragged) < photos.indexOf(over);
    const sameRow = Math.abs(box.top - this.dragged.getBoundingClientRect().top) < box.height / 2;
    const middle = box.left + box.width / 2;
    if (sameRow && (forward ? event.clientX < middle : event.clientX > middle)) return;

    forward ? over.after(this.dragged) : over.before(this.dragged);
  }

  drop(event) {
    if (this.dragged) event.preventDefault();
  }

  dragEnd() {
    this.dragged?.classList.remove("story-photo--dragging");
    this.dragged = null;
  }

  /** The arrow keys on the grip move the photo in the order. */
  moveByKey(event) {
    const earlier = event.key === "ArrowLeft" || event.key === "ArrowUp";
    if (!earlier && event.key !== "ArrowRight" && event.key !== "ArrowDown") return;

    event.preventDefault();
    const photo = event.target.closest(PHOTO);
    const photos = this.photoTargets;
    const other = photos[photos.indexOf(photo) + (earlier ? -1 : 1)];
    if (!other) return;

    earlier ? other.before(photo) : other.after(photo);
    // ⚠️ A node that moves loses the focus.
    photo.querySelector(".story-photo__grip")?.focus();
  }

  /**
   * Asks before it posts, because the app cannot delete a story. A story for later does not ask.
   * @param {SubmitEvent} event
   */
  submit(event) {
    if (this.confirmed || this.fields.later) {
      this.confirmed = false;
      this.submitTarget.loading = true;
      return;
    }

    event.preventDefault();
    const count = this.photoTargets.length;
    this.dialogTarget.label = t(this.words, "confirm_title", { count });
    this.dialogTextTarget.textContent = t(this.words, "confirm_text", { count, account: this.accountValue });
    this.dialogTarget.open = true;
  }

  confirm() {
    this.dialogTarget.open = false;
    this.confirmed = true;
    this.element.requestSubmit();
  }

  /** Frees the button after a failure. ⚠️ With no response, the server can still have the stories. */
  submitted({ detail }) {
    if (detail.success) return;

    this.submitTarget.loading = false;
    if (!detail.fetchResponse) toast(t(this.words, "submit_unreachable"), "danger");
  }
}
