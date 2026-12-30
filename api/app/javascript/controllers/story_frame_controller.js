import { Controller } from "@hotwired/stimulus";
import { PointerGrip } from "../lib/pointer_grip";
import { fillZoom, HEIGHT, layout, startZoom, WIDTH } from "../lib/story_frame";

const ZOOM_STEP = 0.05;

// The part of the frame that one press of an arrow key moves the photo, alone and with Shift.
const NUDGE = 0.005;
const LARGE_NUDGE = 0.05;

// The pixels of the canvas outside the frame, on each side. ⚠️ _social-story.scss has the same number.
const BACKDROP_MARGIN = 30;

const ARROWS = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };

/**
 * The 9:16 frame of one photo of a story. The owner moves and zooms the photo directly in it, and the frame
 * shows what goes out. Three hidden fields hold the framing.
 */
export default class extends Controller {
  static targets = ["frame", "backdrop", "image", "handle", "framing", "zoom", "x", "y"];

  connect() {
    this.pointers = new PointerGrip();
    // ⚠️ The image can load before Stimulus connects, for example after a refusal.
    if (this.ready) this.loaded();
  }

  /** @returns {boolean} True when the size of the photo is known. */
  get ready() {
    return this.imageTarget.naturalWidth > 0;
  }

  get size() {
    return { width: this.imageTarget.naturalWidth, height: this.imageTarget.naturalHeight };
  }

  /** @returns {{zoom: number, x: number, y: number}} The framing in the hidden fields. */
  get view() {
    return { zoom: Number(this.zoomTarget.value) || 1, x: Number(this.xTarget.value), y: Number(this.yTarget.value) };
  }

  /**
   * Draws the frame for a new picture. ⚠️ It also runs when the stored copy replaces the file of the owner,
   * and the framing must then stay.
   */
  loaded() {
    this.drawBackdrop();
    const { width, height } = this.size;
    this.show(this.zoomTarget.value ? this.view : { zoom: startZoom(width, height), x: 0, y: 0 });
  }

  /**
   * Draws the background: the photo, small, at the size that covers the frame. The stylesheet blurs it.
   *
   * ⚠️ A CSS blur fades at the edge of its element, thus the canvas is larger than the frame by
   * `BACKDROP_MARGIN`. The first picture fills that margin, and the second one is what the frame shows.
   */
  drawBackdrop() {
    const canvas = this.backdropTarget;
    const { width, height } = this.size;
    canvas.width = WIDTH / 10 + 2 * BACKDROP_MARGIN;
    canvas.height = HEIGHT / 10 + 2 * BACKDROP_MARGIN;
    const context = canvas.getContext("2d");
    for (const margin of [0, BACKDROP_MARGIN]) {
      const scale = Math.max((canvas.width - 2 * margin) / width, (canvas.height - 2 * margin) / height);
      const size = [width * scale, height * scale];
      context.drawImage(this.imageTarget, (canvas.width - size[0]) / 2, (canvas.height - size[1]) / 2, ...size);
    }
  }

  /** Starts a drag. A finger must first select the photo with a tap, or the page could not scroll. */
  grab(event) {
    if (!this.ready || event.button !== 0) return;
    if (event.pointerType === "touch" && document.activeElement !== this.handleTarget) return;

    this.handleTarget.setPointerCapture(event.pointerId);
    this.pointers.set(event.pointerId, event);
  }

  /** Moves the photo with one pointer. Two fingers also zoom, at the point between them. */
  drag(event) {
    if (!this.pointers.has(event.pointerId)) return;

    const { dx, dy, zoom, x, y } = this.pointers.move(event);
    const box = this.frameTarget.getBoundingClientRect();
    this.move(dx / box.width, dy / box.height);
    if (zoom) this.zoomAt(2 ** zoom, x, y);
  }

  drop(event) {
    this.pointers.delete(event.pointerId);
  }

  /** The arrow keys move the photo, and + and - zoom. */
  key(event) {
    if (!this.ready || event.metaKey || event.ctrlKey || event.altKey) return;

    if (ARROWS[event.key]) {
      const [x, y] = ARROWS[event.key];
      const step = event.shiftKey ? LARGE_NUDGE : NUDGE;
      this.move(x * step, y * step);
    } else if (event.key === "+" || event.key === "=") {
      this.zoomBy(1 + ZOOM_STEP);
    } else if (event.key === "-") {
      this.zoomBy(1 / (1 + ZOOM_STEP));
    } else {
      return;
    }
    event.preventDefault();
  }

  /** Zooms at the pointer. A pinch on a trackpad is a wheel event with `ctrlKey`. */
  wheel(event) {
    if (!this.ready || (!event.ctrlKey && !event.metaKey)) return;

    event.preventDefault();
    // One notch of a mouse wheel is as much as 120, and one event of a pinch is about 1 to 10.
    this.zoomAt(2 ** Math.min(0.2, Math.max(-0.2, -event.deltaY * 0.01)), event.clientX, event.clientY);
  }

  /** The Fit and Fill buttons. Each one also puts the photo back in the center. */
  fitOrFill() {
    if (!this.ready) return;

    const { width, height } = this.size;
    this.show({ zoom: this.framingTarget.value === "fill" ? fillZoom(width, height) : 1, x: 0, y: 0 });
  }

  /** @param {number} x A part of the width of the frame. @param {number} y A part of its height. */
  move(x, y) {
    const view = this.view;
    this.show({ ...view, x: view.x + x, y: view.y + y });
  }

  /** Zooms and keeps one point of the screen in place. */
  zoomAt(factor, clientX, clientY) {
    const box = this.frameTarget.getBoundingClientRect();
    this.zoomBy(factor, (clientX - box.left) / box.width - 0.5, (clientY - box.top) / box.height - 0.5);
  }

  /**
   * @param {number} factor
   * @param {number} [x] The point that stays in place, from the center of the frame, as a part of its width.
   * @param {number} [y] The same, as a part of its height.
   */
  zoomBy(factor, x = 0, y = 0) {
    const view = this.view;
    const { zoom } = layout({ ...this.size, ...view, zoom: view.zoom * factor });
    const change = zoom / view.zoom;
    this.show({ zoom, x: x + (view.x - x) * change, y: y + (view.y - y) * change });
  }

  /** Writes a framing in the fields, and draws it. */
  show(view) {
    const { width, height } = this.size;
    const { zoom, x, y, scale, left, top } = layout({ width, height, ...view });
    this.zoomTarget.value = zoom.toFixed(5);
    this.xTarget.value = x.toFixed(5);
    this.yTarget.value = y.toFixed(5);

    // ⚠️ In percent of the frame, thus a new size of the window needs no code.
    Object.assign(this.imageTarget.style, {
      width: `${((width * scale) / WIDTH) * 100}%`,
      left: `${(left / WIDTH) * 100}%`,
      top: `${(top / HEIGHT) * 100}%`,
    });
    // The rounded zoom can be a little below the zoom that fills the frame.
    this.framingTarget.value = zoom >= fillZoom(width, height) - 0.001 ? "fill" : "fit";
  }
}
