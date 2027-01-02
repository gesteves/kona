/**
 * The pointers that hold one picture, by pointer id. One pointer moves the picture, and two also zoom it.
 */
export class PointerGrip extends Map {
  /**
   * Moves one pointer of the grip.
   * @param {PointerEvent} event
   * @returns {{dx: number, dy: number, zoom: number, x: number, y: number}} The move of the center of the
   *   pointers, the change of the zoom as a power of 2, and the center. All in pixels of the screen.
   */
  move(event) {
    const before = this.center();
    this.set(event.pointerId, event);
    const { x, y, spread } = this.center();
    const zoom = before.spread && spread ? Math.log2(spread / before.spread) : 0;
    return { dx: x - before.x, dy: y - before.y, zoom, x, y };
  }

  /** @returns {{x: number, y: number, spread: number}} The center of the pointers, and the distance between two. */
  center() {
    const [first, second = first] = this.values();
    return {
      x: (first.clientX + second.clientX) / 2,
      y: (first.clientY + second.clientY) / 2,
      spread: Math.hypot(first.clientX - second.clientX, first.clientY - second.clientY),
    };
  }
}
