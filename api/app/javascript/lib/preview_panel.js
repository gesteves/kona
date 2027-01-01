import { csrfHeader } from "./csrf";
import { t } from "./i18n";

// How long a change must be quiet before this reads the draft again. ⚠️ Each read is a request, and it
// can read the page of a link. Thus it must not run while the owner types.
const PREVIEW_DEBOUNCE = 600;

/**
 * The Preview panel of the Social page: the draft as one network will receive it. The
 * `social` controller makes one, and gives it each element that it needs.
 */
export class PreviewPanel {
  /**
   * @param {object} options
   * @param {HTMLFormElement} options.form The form of the draft, which goes to the action.
   * @param {function(): string} options.url Gives the URL of the preview action.
   * @param {HTMLElement} options.body The element that holds one group for each network.
   * @param {HTMLElement} options.empty The line for a panel with no preview.
   * @param {HTMLElement} options.switcher The radio group with one choice for each network.
   * @param {HTMLElement} options.spinner
   * @param {HTMLTemplateElement} options.groupTemplate One network, and its posts below it.
   * @param {HTMLTemplateElement} options.rowTemplate One post of a thread.
   * @param {function(): HTMLElement[]} options.networks Gives the checkbox of each network.
   * @param {object} options.words The i18n table of the controller.
   */
  constructor({ form, url, body, empty, switcher, spinner, groupTemplate, rowTemplate, networks, words }) {
    this.form = form;
    this.url = url;
    this.body = body;
    this.empty = empty;
    this.switcher = switcher;
    this.spinner = spinner;
    this.groupTemplate = groupTemplate;
    this.rowTemplate = rowTemplate;
    this.networks = networks;
    this.words = words;
  }

  /** Stops the refresh that waits and the request that is out. */
  stop() {
    clearTimeout(this.timer);
    this.seq = (this.seq ?? 0) + 1;
    this.aborter?.abort();
  }

  /**
   * Reads the draft again after the owner changes something and then stops.
   */
  scheduleRefresh() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.load(), PREVIEW_DEBOUNCE);
  }

  /** Takes the preview away, for a draft with nothing in it. */
  clear() {
    this.stop();
    this.spinner.hidden = true;
    this.showMessage("preview_empty");
  }

  /**
   * Shows the preview of one network: the one of the switcher, or the first one that the owner
   * ticked when that one is off. The switcher offers only the networks that are on.
   *
   * ⚠️ The action answers with every CONNECTED network, thus this needs no request of its own.
   */
  filter() {
    const wanted = this.networks().filter((box) => box.checked && !box.disabled)
                       .map((box) => box.value);
    // ⚠️ The arrow keys of a <wa-radio-group> skip a disabled radio, and not a hidden one.
    this.switcher.querySelectorAll("wa-radio").forEach((radio) => {
      radio.hidden = radio.disabled = !wanted.includes(radio.value);
    });
    const current = wanted.includes(this.switcher.value) ? this.switcher.value : wanted[0] ?? null;
    if (this.switcher.value !== current) this.switcher.value = current;

    const groups = [ ...this.body.querySelectorAll("[data-preview-network]") ];
    groups.forEach((group) => {
      group.hidden = group.dataset.previewNetwork !== current;
    });
    if (groups.length === 0) return;

    this.empty.textContent = current ? "" : t(this.words, "preview_no_network");
    this.empty.hidden = !!current;
  }

  /**
   * Fills the panel with the draft as each network will receive it. ⚠️ The old preview stays until the
   * answer comes, or the panel would flash at each pause of the owner.
   *
   * ⚠️ `FormData(this.form)` sends every field that a real submit sends, thus the request needs
   * no list of the fields.
   * ⚠️ It sends the CSRF token in a header of its own, from `lib/csrf.js`. No spec can prove that
   * the token in the body alone would pass, because the test environment has no token.
   */
  async load() {
    if (!this.body.hasChildNodes()) {
      this.empty.hidden = true;
      this.spinner.hidden = false;
    }

    // ⚠️ An older answer must not write over a newer one. It is the rule that `social-post#preview`
    // follows for the card of a link.
    this.seq = (this.seq ?? 0) + 1;
    const seq = this.seq;

    this.aborter?.abort();
    this.aborter = new AbortController();
    try {
      const response = await fetch(this.url(), {
        method: "POST",
        headers: { Accept: "application/json", ...csrfHeader() },
        body: new FormData(this.form),
        signal: this.aborter.signal,
      });
      if (seq !== this.seq) return;

      if (!response.ok) return this.showMessage("preview_failed");
      const draft = await response.json();
      if (seq === this.seq) this.show(draft);
    } catch {
      if (seq === this.seq) this.showMessage("preview_failed");
    } finally {
      if (seq === this.seq) this.spinner.hidden = true;
    }
  }

  /**
   * Writes one group for each network, with its posts.
   * @param {object} draft The answer of the preview action.
   */
  show(draft) {
    const networks = draft?.networks ?? [];
    if (networks.length === 0) return this.showMessage("preview_empty");

    this.empty.hidden = true;
    this.body.replaceChildren(...networks.map((network) => {
      const group = this.cloneTemplate(this.groupTemplate, ".social-preview__group");
      // ⚠️ `filter` reads this to find the group of a network.
      group.dataset.previewNetwork = network.key;
      group.append(...network.posts.map((post) => this.card(network, post)));
      return group;
    }));
    this.filter();
  }

  /**
   * One post of one network.
   * @param {object} network
   * @param {object} post
   * @returns {HTMLElement}
   */
  card(network, post) {
    const card = this.cloneTemplate(this.rowTemplate, ".preview-post");
    const part = (name) => card.querySelector(`[data-preview-${name}]`);

    // The icon is the one of the "Post to" list, because only the server can make an icon.
    const icon = this.networks().find((box) => box.value === network.key)?.querySelector("[data-network-icon] svg");
    if (icon) part("icon").append(icon.cloneNode(true));
    part("name").textContent = network.name;
    part("account").textContent = network.account ?? "";
    part("text").replaceChildren(...this.textNodes(post.segments));

    part("count").hidden = !post.over;
    if (post.over) part("count").textContent = t(this.words, "preview_over", { length: post.length, limit: post.limit });

    // The topic. Only one network takes one.
    if (post.topic) {
      part("topic").textContent = post.topic;
      part("topic").hidden = false;
    }

    // The link of a network that keeps it out of the text and whose card this app cannot draw.
    // ⚠️ It reuses `textNodes`, thus this address opens in the same way as one inside a text.
    if (post.link) {
      part("link").replaceChildren(...this.textNodes([ { text: post.link, url: post.link } ]));
      part("link").hidden = false;
    }

    // ⚠️ Only Bluesky carries a card: this app builds its embed, and Meta renders its own attachment
    // for Threads.
    if (post.card) this.fillLinkCard(part, post.card);

    // ⚠️ The action sends the photos only for a network that takes them. Each `src` is the path of our
    // own store.
    if (post.photos?.length) {
      part("photos").replaceChildren(...post.photos.map((photo) => {
        const image = document.createElement("img");
        image.src = photo.path;
        image.alt = photo.alt ?? "";
        return image;
      }));
      part("photos").hidden = false;
    }

    return card;
  }

  /**
   * Fills the website card of a post.
   *
   * ⚠️ The composer and this panel do NOT draw the same set of cards, on purpose. This one is what the
   * network will render, thus the action sends none for a page with no og: tags. The card of the
   * composer says which link the post carries, thus it draws one for that same page.
   * @param {function(string): HTMLElement} part Gives an element of the post by its name.
   * @param {object} link The website card, from the action.
   */
  fillLinkCard(part, link) {
    part("card-host").textContent = link.host ?? "";
    part("card-title").textContent = link.title ?? "";
    part("card-image").hidden = !link.image_path;
    if (link.image_path) part("card-image").src = link.image_path;

    // ⚠️ The badge shows for the standard.site card ALONE, which the owner cannot know without it.
    part("card-kind").hidden = !link.standard_site;
    if (link.standard_site) part("card-kind").textContent = t(this.words, "shared.standard_site");

    part("card").hidden = false;
  }

  /**
   * The text of one network, in pieces, with each link as a link.
   *
   * ⚠️ A Markdown link shows its words and never its address, thus an `<a>` is the only thing
   * that says where those words point.
   * ⚠️ It writes each piece with `textContent` and `href`, and never with HTML. The action gives
   * a `url` that is http or https only, thus no draft can make a `javascript:` link.
   * @param {Array<{text: string, url?: string}>} segments
   * @returns {Node[]}
   */
  textNodes(segments) {
    return (segments ?? []).map((segment) => {
      if (!segment.url) return document.createTextNode(segment.text);

      const link = document.createElement("a");
      link.href = segment.url;
      link.textContent = segment.text;
      // ⚠️ The page holds the draft. A link that replaced this page would lose it.
      link.target = "_blank";
      link.rel = "noopener noreferrer";

      return link;
    });
  }

  /**
   * Shows one line in place of the preview. ⚠️ A panel that stays empty says nothing at all.
   * @param {string} key A key below `admin.js.social`.
   */
  showMessage(key) {
    this.body.replaceChildren();
    this.empty.textContent = t(this.words, key);
    this.empty.hidden = false;
  }

  /**
   * @param {HTMLTemplateElement} template
   * @param {string} selector
   * @returns {HTMLElement}
   */
  cloneTemplate(template, selector) {
    return template.content.cloneNode(true).querySelector(selector);
  }
}
