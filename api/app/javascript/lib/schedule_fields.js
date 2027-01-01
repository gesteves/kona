import { t } from "./i18n";

/**
 * The schedule fields of a form of the Social page. Refer to admin/social/_action_bar.html.erb.
 */
export class ScheduleFields {
  /**
   * @param {object} controller The Stimulus controller of the form, with the targets of the partial.
   * @param {object} words Its i18n table, with `post_now`, `incomplete`, and `scheduled`.
   */
  constructor(controller, words) {
    this.controller = controller;
    this.words = words;

    // ⚠️ The date and the time carry no zone, and this value gives them one. With no JavaScript
    // the field stays empty and the server falls back to TIME_ZONE.
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    if (zone) controller.timeZoneTarget.value = zone;
  }

  /**
   * Writes the moment of a post that the owner edits, in the zone of the browser. ⚠️ It removes the
   * attribute, thus a snapshot of Turbo keeps a moment that the owner changed.
   */
  fill() {
    const { dateTarget, timeTarget } = this.controller;
    const at = new Date(dateTarget.dataset.at ?? "");
    if (Number.isNaN(at.valueOf())) return;

    const two = (number) => String(number).padStart(2, "0");
    dateTarget.value = `${at.getFullYear()}-${two(at.getMonth() + 1)}-${two(at.getDate())}`;
    timeTarget.value = `${two(at.getHours())}:${two(at.getMinutes())}`;
    delete dateTarget.dataset.at;
  }

  /** @returns {boolean} True while the choice is Later. */
  get on() {
    return this.controller.scheduleTarget.value === "1";
  }

  /** Shows or hides the date and the time. */
  toggle() {
    const { scheduleFieldsTarget, dateTarget, timeTarget } = this.controller;
    scheduleFieldsTarget.hidden = !this.on;

    // ⚠️ `required` follows the choice, and it is not in the markup. A required control inside a
    // hidden block would refuse "Post now", and the browser cannot show that message on an element
    // that nobody can see.
    dateTarget.required = this.on;
    timeTarget.required = this.on;
  }

  /**
   * The moment that the two fields name.
   * @returns {Date|null} The moment, or null when a field is empty or cannot be read.
   */
  get at() {
    const date = this.controller.dateTarget.value;
    const time = this.controller.timeTarget.value;
    if (!date || !time) return null;

    // The value of each field is local wire format, thus this parses as local time and it does no
    // conversion. The zone of the browser is what the hidden field sends.
    const at = new Date(`${date}T${time}`);
    return Number.isNaN(at.valueOf()) ? null : at;
  }

  /** @returns {boolean} True while the choice is Later and the fields name no moment. */
  get incomplete() {
    return this.on && !this.at;
  }

  /**
   * ⚠️ A moment that has passed is NOT a schedule: the action then posts at once.
   * `SocialSchedule#scheduled_at` reads it the same way.
   * @returns {boolean} True when the form posts later.
   */
  get later() {
    return this.on && this.at?.getTime() > Date.now();
  }

  /** @returns {string} What the submit button will do, in its own words. */
  get label() {
    if (this.incomplete) return t(this.words, "incomplete");
    if (!this.later) return t(this.words, "post_now");

    return t(this.words, "scheduled", {
      at: this.at.toLocaleString(undefined, {
        month: "long", day: "numeric", hour: "numeric", minute: "2-digit"
      })
    });
  }
}
