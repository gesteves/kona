import { Controller } from "@hotwired/stimulus";
import { i18nTable, t } from "../lib/i18n";
import { toast } from "../lib/toast";
import { csrfHeader } from "../lib/csrf";

/**
 * The status of the site at the end of the nav, and its Republish form: one delay in minutes, where
 * zero is "now".
 *
 * The label of the submit button says what the current value does. That label is the only thing
 * that tells the owner "now" from "later", thus it must follow each edit of the field.
 */
export default class extends Controller {
  static targets = ["summary", "status", "trigger", "form", "minutes", "label"];

  connect() {
    // ⚠️ The words come from the locale file, through the `data-admin-i18n` attribute. Read the
    // table here: it is synchronous, and `relabel` runs at each keystroke.
    this.words = i18nTable(this.element);
    // ⚠️ The attribute, and not the property: it is the value that the server rendered, thus a
    // submit can put it back after the owner picked another delay.
    this.defaultMinutes = this.minutesTarget.getAttribute("value");
    // ⚠️ It waits for the definition. Before the upgrade, the `value` of the field is undefined,
    // and the label would then stay at the plain word for a value that is correct.
    customElements.whenDefined("wa-number-input").then(() => this.relabel());
  }

  /** Shows the form in place of the status, and moves the focus into its field. */
  open() {
    this.summaryTarget.hidden = true;
    this.formTarget.hidden = false;
    this.minutesTarget.focus();
  }

  /** Shows the status again, and moves the focus back to the button that opened the form. */
  cancel() {
    this.reset();
    this.triggerTarget.focus();
  }

  /**
   * Writes what the submit button does into its label.
   *
   * A value outside the limits gets the plain word, because the delay is then unknown. The field is
   * `required` and it has a min, a max, and a step, thus the browser stops that submit.
   */
  relabel() {
    const minutes = this.minutes;

    if (minutes === null) {
      this.labelTarget.textContent = t(this.words, "plain");
    } else if (minutes === 0) {
      this.labelTarget.textContent = t(this.words, "now");
    } else {
      this.labelTarget.textContent = t(this.words, "scheduled", { count: minutes });
    }
  }

  /**
   * Starts the republish with fetch, and puts the answer in a toast and in the status line.
   *
   * ⚠️ It stops the native submit. A native submit navigates the admin, and this form is on each
   * admin page. Thus that navigation would remove an unsaved draft of the Social page.
   *
   * ⚠️ It closes the More sheet of a phone. That sheet is modal, thus the toast behind it would be
   * inert, and a screen reader would not read it.
   *
   * ⚠️ It sends the CSRF token in a header. The admin does not skip the forgery protection.
   */
  async submit(event) {
    event.preventDefault();
    // ⚠️ Read the form before the reset, which puts the delay back to its default.
    const body = new FormData(this.formTarget);
    this.cancel();
    this.element.closest("wa-page")?.hideNavigation?.();

    try {
      const response = await fetch(this.formTarget.action, {
        method: "POST",
        headers: { Accept: "application/json", ...csrfHeader() },
        body,
      });
      const answer = await response.json().catch(() => ({}));
      toast(answer.message || t(this.words, "unreachable"), response.ok ? "success" : "danger");
      if (response.ok && answer.message) this.showStatus(answer.message);
    } catch {
      toast(t(this.words, "unreachable"), "danger");
    }
  }

  /**
   * Writes one sentence into the status line, which is hidden when the server knows no time.
   * @param {string} message The sentence.
   */
  showStatus(message) {
    this.statusTarget.textContent = message;
    this.statusTarget.hidden = false;
  }

  /**
   * Hides the form and puts the delay back to the value of the server.
   *
   * ⚠️ The form stays in the DOM after a submit, thus a delay that the owner picked one time would
   * still be there the next time that they open it.
   */
  reset() {
    this.formTarget.hidden = true;
    this.summaryTarget.hidden = false;
    this.minutesTarget.value = this.defaultMinutes;
    this.relabel();
  }

  /**
   * The delay of the field, or null when it is empty or outside the limits of the markup.
   * @returns {number|null}
   */
  get minutes() {
    const value = this.minutesTarget.value;
    if (value === "" || value == null) return null;

    const minutes = Number(value);
    const [min, max, step] = ["min", "max", "step"].map((name) => Number(this.minutesTarget.getAttribute(name)));
    if (!Number.isInteger(minutes) || minutes < min || minutes > max || (minutes - min) % step !== 0) return null;

    return minutes;
  }
}
