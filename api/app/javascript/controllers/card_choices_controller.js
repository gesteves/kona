import { Controller } from "@hotwired/stimulus";
import { i18nTable, t } from "../lib/i18n";

/**
 * The stats or the charts of a card. The rows that are on come first, and the owner can change their
 * order with a pointer or with the arrow keys. At the maximum, each other row is disabled. The server
 * renders the first state, and it applies the same maximum.
 *
 * ⚠️ The order of the fields in the page is the order that the form sends.
 */
export default class extends Controller {
  static targets = ["list", "row", "limitHint", "unlimitedHint", "notice"];
  static values = { max: Number, unlimited: Boolean };

  initialize() {
    // The first order of the rows. A row that the owner turns off goes back to its place in it.
    this.places = new Map();
  }

  connect() {
    this.words = i18nTable(this.element);
  }

  rowTargetConnected(row) {
    if (!this.places.has(row)) this.places.set(row, this.places.size);
  }

  /** The rows that are on the card, in their order. */
  get chosen() {
    return this.rowTargets.filter((row) => this.box(row).checked);
  }

  box(row) {
    return row.querySelector("[name]");
  }

  /**
   * When the maximum starts again, turns off the rows after it, as the server does.
   * @param {boolean} unlimited
   * @param {boolean|undefined} previous It is undefined at the start, when the server state is correct.
   */
  unlimitedValueChanged(unlimited, previous) {
    if (previous === undefined) return;

    if (!unlimited) {
      this.chosen.slice(this.maxValue).forEach((row) => {
        this.box(row).checked = false;
      });
    }
    this.limitHintTargets.forEach((hint) => {
      hint.hidden = unlimited;
    });
    this.unlimitedHintTargets.forEach((hint) => {
      hint.hidden = !unlimited;
    });
    this.arrange();
  }

  /**
   * After a row goes on or off, puts it at the end of the rows that are on, or back in its place.
   * @param {Event} event The `change` of its checkbox.
   */
  update(event) {
    const changed = event.target.closest("li");
    this.arrange(changed);
    // ⚠️ An element that moves loses the focus.
    this.box(changed).focus({ preventScroll: true });
  }

  /** @param {HTMLElement} [last] The row that goes after the other ones that are on. */
  arrange(last) {
    const on = this.chosen.sort((a, b) => (a === last) - (b === last));
    const off = this.rowTargets.filter((row) => !on.includes(row)).sort((a, b) => this.places.get(a) - this.places.get(b));
    const full = !this.unlimitedValue && on.length >= this.maxValue;
    this.listTarget.append(...on, ...off);
    on.forEach((row) => this.show(row, true, false));
    off.forEach((row) => this.show(row, false, full));
    this.label();
  }

  show(row, on, disabled) {
    row.toggleAttribute("data-on", on);
    row.querySelector("wa-button, button").hidden = !on;
    this.box(row).disabled = disabled;
  }

  /** Writes the position of each row in the name of its handle. */
  label() {
    const on = this.chosen;
    on.forEach((row, index) => {
      row.querySelector("[data-grip-label]").textContent =
        t(this.words, "reorder", { name: row.dataset.name, position: index + 1, count: on.length });
    });
  }

  /** Starts a drag. @param {PointerEvent} event */
  grab(event) {
    if (event.button !== 0) return;

    event.currentTarget.setPointerCapture(event.pointerId);
    this.dragged = event.currentTarget.closest("li");
    this.dragged.toggleAttribute("data-dragging", true);
    this.moved = false;
  }

  /** Moves the row with the pointer. @param {PointerEvent} event */
  drag({ clientY }) {
    if (!this.dragged) return;

    const middle = (row) => {
      const { top, height } = row.getBoundingClientRect();
      return top + height / 2;
    };
    const down = this.neighbor(this.dragged, 1);
    const up = this.neighbor(this.dragged, -1);
    if (down && clientY > middle(down)) this.shift(this.dragged, 1);
    else if (up && clientY < middle(up)) this.shift(this.dragged, -1);
  }

  drop() {
    const row = this.dragged;
    if (!row) return;

    row.removeAttribute("data-dragging");
    this.dragged = null;
    if (this.moved) this.commit(row);
  }

  /** Moves the row with the arrow keys. @param {KeyboardEvent} event */
  key(event) {
    const step = { ArrowUp: -1, ArrowDown: 1 }[event.key];
    if (!step) return;

    event.preventDefault();
    const row = event.currentTarget.closest("li");
    if (!this.neighbor(row, step)) return;

    this.shift(row, step);
    this.commit(row);
  }

  /** @returns {HTMLElement|undefined} The row before (-1) or after (1) this one, when it is on. */
  neighbor(row, step) {
    const on = this.chosen;
    return on[on.indexOf(row) + step];
  }

  /**
   * Moves a row one place. ⚠️ It moves the other row: an element that moves loses the focus and the
   * pointer.
   */
  shift(row, step) {
    const other = this.neighbor(row, step);
    step > 0 ? row.before(other) : row.after(other);
    this.moved = true;
  }

  /** Tells a screen reader the new position, and tells the form. */
  commit(row) {
    this.label();
    this.noticeTarget.textContent = t(this.words, "moved", { name: row.dataset.name, position: this.chosen.indexOf(row) + 1 });
    this.element.dispatchEvent(new Event("input", { bubbles: true }));
  }
}
