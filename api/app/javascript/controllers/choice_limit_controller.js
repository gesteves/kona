import { Controller } from "@hotwired/stimulus";

/**
 * Keeps a group of switches at or below a maximum: when the maximum is on, each other switch is
 * disabled until the owner turns one off. The server renders the first state, and it also applies the
 * same maximum.
 */
export default class extends Controller {
  static targets = ["choice"];
  static values = { max: Number };

  /** Sets which switches the owner can turn on. */
  update() {
    const full = this.choiceTargets.filter((choice) => choice.checked).length >= this.maxValue;
    this.choiceTargets.forEach((choice) => {
      choice.disabled = full && !choice.checked;
    });
  }
}
