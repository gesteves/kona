import { Controller } from "@hotwired/stimulus";

/**
 * Keeps a group of switches at or below a maximum: when the maximum is on, each other switch is
 * disabled until the owner turns one off. The server renders the first state, and it also applies the
 * same maximum. `unlimited` stops the maximum.
 */
export default class extends Controller {
  static targets = ["choice", "hint"];
  static values = { max: Number, unlimited: Boolean };

  /**
   * When the maximum starts again, turns off the switches after it, as the server does.
   * @param {boolean} unlimited
   * @param {boolean|undefined} previous It is undefined at the start, when the server state is correct.
   */
  unlimitedValueChanged(unlimited, previous) {
    if (previous === undefined) return;

    if (!unlimited) {
      this.choiceTargets.filter((choice) => choice.checked).slice(this.maxValue).forEach((choice) => {
        choice.checked = false;
      });
    }
    this.hintTargets.forEach((hint) => {
      hint.hidden = unlimited;
    });
    this.update();
  }

  /** Sets which switches the owner can turn on. */
  update() {
    const full = !this.unlimitedValue && this.choiceTargets.filter((choice) => choice.checked).length >= this.maxValue;
    this.choiceTargets.forEach((choice) => {
      choice.disabled = full && !choice.checked;
    });
  }
}
