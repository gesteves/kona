import { Controller } from "@hotwired/stimulus";

// The width of a card, in its own pixels. A move is in these pixels, at zoom 0.
const CARD_WIDTH = 1080;

const ZOOM_STEP = 0.05;
const MAX_ZOOM = 2;
const MAX_MOVE = 3000;

// The pixels of the card that one press of an arrow key moves the map, alone and with Shift.
const NUDGE = 4;
const LARGE_NUDGE = 40;

const ARROWS = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };

const clamp = (value, limit) => Math.min(limit, Math.max(-limit, value));

/**
 * Moves and zooms the map of one share card, directly on its image.
 *
 * The image comes from the server, and a new one takes about a second. Thus a layer with a larger map
 * goes on top of it and follows the pointer, until the new image is there. The three hidden fields
 * hold the position, and the map-preview controller reads them with the rest of the form.
 *
 * ⚠️ The math is the math of `ShareCardMap::Frame`. A difference makes the map jump at the end.
 */
export default class extends Controller {
  static targets = ["card", "map", "layer", "handle", "zoom", "x", "y"];
  static values = { url: String, top: Number, bleedX: Number, bleedY: Number };

  connect() {
    this.pointers = new Map();
    this.resize = new ResizeObserver(() => this.draw());
    if (this.hasMapTarget) this.resize.observe(this.mapTarget);
  }

  disconnect() {
    this.resize.disconnect();
    this.request = null;
  }

  /** @returns {{zoom: number, x: number, y: number}} The position in the hidden fields. */
  get view() {
    return { zoom: Number(this.zoomTarget.value), x: Number(this.xTarget.value), y: Number(this.yTarget.value) };
  }

  /** The number of screen pixels for one pixel of the card. */
  get scale() {
    return this.mapTarget.clientWidth / CARD_WIDTH;
  }

  /**
   * Gets the layer before the owner needs it. ⚠️ It waits for the image of the card: each request
   * holds a thread of the server.
   */
  prepare() {
    if (this.cardTarget.complete) this.load();
  }

  /** Gets a new layer when there is none, or when the one here is for an older edit or a far position. */
  async load() {
    const key = this.settingsKey();
    if (this.request?.key === key || (this.layer?.key === key && !this.isFar())) return;

    const request = { key, view: this.view, image: new Image() };
    this.request = request;
    request.image.alt = "";
    request.image.draggable = false;
    request.image.src = `${this.urlValue}?${new URLSearchParams(new FormData(this.form))}`;
    const loaded = await new Promise((resolve) => {
      request.image.onload = () => resolve(true);
      request.image.onerror = () => resolve(false);
    });
    if (this.request !== request) return;

    this.request = null;
    if (!loaded) return;
    this.layer = request;
    this.layerTarget.replaceChildren(request.image);
    this.mapTarget.style.aspectRatio = `${CARD_WIDTH} / ${this.mapHeight}`;
    this.draw();
  }

  /** Starts a drag. A finger must first select the map with a tap, or the page could not scroll. */
  grab(event) {
    if (event.button !== 0 || (event.pointerType === "touch" && document.activeElement !== this.handleTarget)) return;

    this.handleTarget.setPointerCapture(event.pointerId);
    this.pointers.set(event.pointerId, event);
    this.load();
  }

  /** Moves the map with one pointer. Two fingers also zoom, at the point between them. */
  drag(event) {
    if (!this.pointers.has(event.pointerId)) return;

    const before = this.grip();
    this.pointers.set(event.pointerId, event);
    const after = this.grip();
    this.move((after.x - before.x) / this.scale, (after.y - before.y) / this.scale);
    if (before.spread && after.spread) this.zoomAt(Math.log2(after.spread / before.spread), after.x, after.y);
    this.moved = true;
  }

  drop(event) {
    if (!this.pointers.delete(event.pointerId) || this.pointers.size || !this.moved) return;

    this.moved = false;
    this.commit();
  }

  /** @returns {{x: number, y: number, spread: number}} The center of the pointers, and the distance between two. */
  grip() {
    const [first, second = first] = this.pointers.values();
    return {
      x: (first.clientX + second.clientX) / 2,
      y: (first.clientY + second.clientY) / 2,
      spread: Math.hypot(first.clientX - second.clientX, first.clientY - second.clientY),
    };
  }

  /** The arrow keys move the map, and + and - zoom. */
  key(event) {
    if (event.metaKey || event.ctrlKey || event.altKey) return;

    if (ARROWS[event.key]) {
      const [x, y] = ARROWS[event.key];
      const step = event.shiftKey ? LARGE_NUDGE : NUDGE;
      this.move(x * step, y * step);
    } else if (event.key === "+" || event.key === "=") {
      this.zoomBy(ZOOM_STEP);
    } else if (event.key === "-") {
      this.zoomBy(-ZOOM_STEP);
    } else {
      return;
    }
    event.preventDefault();
    this.commit();
  }

  /** Zooms at the pointer. A pinch on a trackpad is a wheel event with `ctrlKey`. */
  wheel(event) {
    if (!event.ctrlKey && !event.metaKey) return;

    event.preventDefault();
    // One notch of a mouse wheel is as much as 120, and one event of a pinch is about 1 to 10.
    this.zoomAt(clamp(-event.deltaY * 0.01, 0.2), event.clientX, event.clientY);
    this.commit();
  }

  /** Puts the full route in the frame again. */
  reset() {
    if (!this.hasMapTarget) return;

    this.show({ zoom: 0, x: 0, y: 0 });
    this.commit();
  }

  /**
   * After the image of the card loads or fails, removes the layer. It stays when the owner moved the
   * map again, because this image is then for an older position.
   */
  settled() {
    if (!this.hasMapTarget || this.pointers.size || !this.isCurrent()) return;

    this.layerTarget.hidden = true;
    if (this.element.matches(":hover, :focus-within")) this.load();
  }

  /** @param {number} x The pixels of the card. @param {number} y The same, down. */
  move(x, y) {
    const { zoom, ...view } = this.view;
    this.show({ zoom, x: view.x + x / 2 ** zoom, y: view.y + y / 2 ** zoom });
  }

  /**
   * @param {number} change The steps of zoom.
   * @param {number} [x] The point that stays in place, in pixels of the card from the anchor.
   * @param {number} [y] The same, down.
   */
  zoomBy(change, x = 0, y = 0) {
    const view = this.view;
    const zoom = clamp(view.zoom + change, MAX_ZOOM);
    const shift = 2 ** -zoom - 2 ** -view.zoom;
    this.show({ zoom, x: view.x + x * shift, y: view.y + y * shift });
  }

  /** Zooms and keeps one point of the screen in place. */
  zoomAt(change, clientX, clientY) {
    const box = this.mapTarget.getBoundingClientRect();
    const [x, y] = this.anchor;
    this.zoomBy(change, (clientX - box.left) / this.scale - x, (clientY - box.top) / this.scale - y);
  }

  /** Writes a position in the fields, and shows it in the layer. */
  show({ zoom, x, y }) {
    this.zoomTarget.value = Number(zoom.toFixed(3));
    this.xTarget.value = Number(clamp(x, MAX_MOVE).toFixed(1));
    this.yTarget.value = Number(clamp(y, MAX_MOVE).toFixed(1));
    this.layerTarget.hidden = false;
    this.draw();
  }

  /** Tells the form, thus map-preview gets a new image and saves the position. */
  commit() {
    this.load();
    this.form.dispatchEvent(new Event("input", { bubbles: true }));
  }

  /** Puts the layer where the server will put the map. */
  draw() {
    if (!this.layer) return;

    const { image, view } = this.layer;
    const now = this.view;
    const [anchorX, anchorY] = this.anchor;
    const [x, y] = this.offset();
    Object.assign(image.style, {
      width: `${image.naturalWidth * this.scale}px`,
      left: `${-this.bleedXValue * this.scale}px`,
      top: `${-this.bleedYValue * this.scale}px`,
      transformOrigin: `${(anchorX + this.bleedXValue) * this.scale}px ${(anchorY + this.bleedYValue) * this.scale}px`,
      transform: `translate(${x * this.scale}px, ${y * this.scale}px) scale(${2 ** (now.zoom - view.zoom)})`,
    });
  }

  /** @returns {number[]} The move from the position of the layer to the position now, in pixels of the card. */
  offset() {
    const now = this.view;
    return ["x", "y"].map((axis) => (now[axis] - this.layer.view[axis]) * 2 ** now.zoom);
  }

  /** @returns {boolean} True when the layer is near its edge, or not clear. */
  isFar() {
    const [x, y] = this.offset();
    return Math.abs(x) > this.bleedXValue / 2 || Math.abs(y) > this.bleedYValue / 2 ||
      Math.abs(this.view.zoom - this.layer.view.zoom) > 0.5;
  }

  /** @returns {boolean} True when the image of the card shows the position in the fields. */
  isCurrent() {
    const query = new URL(this.cardTarget.src, window.location.origin).searchParams;
    return [this.zoomTarget, this.xTarget, this.yTarget].every(({ name, value }) => (query.get(name) ?? value) === value);
  }

  /** The height of the map, which the size of the layer gives. */
  get mapHeight() {
    return this.layer.image.naturalHeight - 2 * this.bleedYValue;
  }

  /** The point of the map that the zoom keeps in place, in pixels of the card. */
  get anchor() {
    const height = this.layer ? this.mapHeight : this.mapTarget.clientHeight / this.scale;
    return [CARD_WIDTH / 2, (height + this.topValue) / 2];
  }

  get form() {
    return this.zoomTarget.form;
  }

  /** @returns {string} The settings that are not the position of a map. */
  settingsKey() {
    return new URLSearchParams([...new FormData(this.form)].filter(([name]) => !/_(zoom|x|y)\]$/.test(name))).toString();
  }
}
