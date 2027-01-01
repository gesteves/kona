import { t } from "./i18n";

const list = (items) => new Intl.ListFormat("en").format(items);

/**
 * The post settings of the Social page: the section of each network in the dialog, and the lines of the
 * row that opens it.
 *
 * ⚠️ `SocialSettings` has the same rules on the server: the lock of the Mastodon quotes, and a Bluesky
 * limit that needs at least one choice.
 */
export class PostSettings {
  /**
   * @param {object} options
   * @param {HTMLElement} options.row The button that opens the dialog.
   * @param {HTMLElement} options.lines The element of the row that holds its lines.
   * @param {HTMLElement} options.fields The element that holds the section of each network.
   * @param {Function} options.networks Gives the checkbox of each network.
   * @param {object} options.words The words of the controller.
   */
  constructor({ row, lines, fields, networks, words }) {
    Object.assign(this, { row, lines, fields, networks, words });
  }

  /** Follows the ticks and the values of the form. */
  update() {
    const ticked = this.ticked;

    this.fields.querySelectorAll("[data-network]").forEach((section) => {
      section.hidden = !ticked.has(section.dataset.network);
    });
    this.row.hidden = ticked.size === 0;

    this.applyWho();
    this.applyQuoteLock();
    this.writeLines();
  }

  /** Puts each setting back to its default, and that includes the topic. */
  reset() {
    this.fields.querySelectorAll("[data-default]").forEach((control) => {
      const value = control.dataset.default;

      if (control.matches("wa-checkbox, wa-switch")) control.checked = value === "true";
      else control.value = value;
      delete control.dataset.picked;
    });
  }

  /** @returns {boolean} True when Bluesky takes replies from some people, and none is ticked. */
  get incomplete() {
    return this.ticked.has("bluesky") && this.value("bluesky", "reply") === "some" && this.who.length === 0;
  }

  /** @returns {Set<string>} The key of each network that gets the post. */
  get ticked() {
    return new Set(this.networks().filter((box) => box.checked && !box.disabled).map((box) => box.value));
  }

  /** @returns {string[]} The people that can reply at Bluesky. */
  get who() {
    return [...this.fields.querySelectorAll("[name='settings[bluesky][who][]']")]
      .filter((box) => box.checked).map((box) => box.value);
  }

  /**
   * @param {string} network
   * @param {string} name
   * @returns {HTMLElement|null} The control. ⚠️ The tag names keep the hidden "0" of a switch out.
   */
  control(network, name) {
    return this.fields.querySelector(`:is(wa-select, wa-switch)[name='settings[${network}][${name}]']`);
  }

  value(network, name) {
    return this.control(network, name)?.value;
  }

  checked(network, name) {
    return !!this.control(network, name)?.checked;
  }

  /** Shows the people that can reply only while the setting asks for them. */
  applyWho() {
    const group = this.fields.querySelector("[data-settings-who]");
    if (!group) return;

    group.hidden = this.value("bluesky", "reply") !== "some";
    group.querySelector("[data-settings-who-error]").hidden = this.who.length > 0;
  }

  /**
   * Locks the quotes of a private Mastodon post to "nobody", and puts the choice of the owner back
   * after that.
   */
  applyQuoteLock() {
    const quotes = this.control("mastodon", "quotes");
    if (!quotes) return;

    const locked = this.value("mastodon", "visibility") === "private";
    if (locked === quotes.disabled) return;

    if (locked) quotes.dataset.picked = quotes.value;
    quotes.value = locked ? "nobody" : quotes.dataset.picked ?? quotes.dataset.default;
    quotes.disabled = locked;
    quotes.hint = locked ? this.word("mastodon.locked") : "";
  }

  /** Writes one line for each network with a setting that is not its default. */
  writeLines() {
    const lines = this.networks().filter((box) => this.ticked.has(box.value)).flatMap((box) => {
      const notes = this[`${box.value}Notes`]().filter(Boolean);
      if (notes.length === 0) return [];

      const network = box.querySelector(".social-network__name").textContent;
      const line = this.line(this.word("line", { network, notes: notes.join(", ") }), "changed");
      line.classList.toggle("social-settings-row__line--error", box.value === "bluesky" && this.incomplete);
      return [line];
    });

    this.lines.replaceChildren(...(lines.length ? lines : [this.line(this.word("default"))]));
  }

  line(text, modifier) {
    const line = document.createElement("span");
    line.className = "social-settings-row__line";
    if (modifier) line.classList.add(`social-settings-row__line--${modifier}`);
    line.textContent = text;
    return line;
  }

  blueskyNotes() {
    const reply = this.value("bluesky", "reply");
    const who = this.who.map((key) => this.word(`bluesky.who.${key}`));

    return [
      reply === "nobody" && this.word("bluesky.nobody"),
      reply === "some" && (who.length ? this.word("bluesky.some", { who: list(who) }) : this.word("bluesky.incomplete")),
      !this.checked("bluesky", "quotes") && this.word("bluesky.no_quotes"),
    ];
  }

  mastodonNotes() {
    const visibility = this.value("mastodon", "visibility");

    return [
      this.word(`mastodon.visibility.${visibility}`),
      visibility !== "private" && this.word(`mastodon.quotes.${this.value("mastodon", "quotes")}`),
    ];
  }

  threadsNotes() {
    const topic = this.fields.querySelector("[name='topic']")?.value?.trim();

    return [
      this.word(`threads.reply.${this.value("threads", "reply")}`),
      this.checked("threads", "review") && this.word("threads.review"),
      this.checked("threads", "instagram") && this.word("threads.instagram"),
      topic && this.word("threads.topic", { topic }),
    ];
  }

  /** ⚠️ A default has no words in the locale file, thus it gives an empty string and no note. */
  word(key, options) {
    return t(this.words, `settings.${key}`, options);
  }
}
