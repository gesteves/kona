/**
 * Where a photo goes in the 9:16 frame of a story.
 *
 * ⚠️ The server makes the image with `StoryImage::Frame`. A difference between the two posts an image that
 * the owner did not see, and spec/contracts/story_frame_contract_spec.rb compares them.
 */
export const WIDTH = 1080;
export const HEIGHT = 1920;
export const MAX_ZOOM = 3;

// The smallest part of a photo that must stay when a new photo fills the frame. Below it, the photo starts
// with its full picture and a blurred background.
const MIN_KEPT = 0.7;

const clamp = (value, low, high) => Math.min(high, Math.max(low, value));

// The scale that shows the full photo, and the scale that covers the frame.
const scales = (width, height) => [WIDTH / width, HEIGHT / height].sort((a, b) => a - b);

/**
 * @param {number} width The width of the photo.
 * @param {number} height The height of the photo.
 * @returns {number} The zoom that covers the frame. The zoom that shows the full photo is 1.
 */
export function fillZoom(width, height) {
  const [fit, fill] = scales(width, height);
  return fill / fit;
}

/** @returns {number} The zoom of a new photo. */
export function startZoom(width, height) {
  const fill = fillZoom(width, height);
  return 1 / fill >= MIN_KEPT ? fill : 1;
}

/**
 * Puts each value in its limits, and gives the place of the photo.
 * @param {object} photo
 * @param {number} photo.width
 * @param {number} photo.height
 * @param {number} photo.zoom
 * @param {number} photo.x The distance between the two centers, as a part of the width of the frame.
 * @param {number} photo.y The same, as a part of the height.
 * @returns {{zoom: number, x: number, y: number, scale: number, left: number, top: number}} `scale`,
 *   `left`, and `top` are in pixels of the image.
 */
export function layout({ width, height, zoom, x, y }) {
  const [fit] = scales(width, height);
  zoom = clamp(zoom, 1, MAX_ZOOM * fillZoom(width, height));
  const scale = fit * zoom;
  const offset = (value, size) => clamp(value, -Math.abs(size - 1) / 2, Math.abs(size - 1) / 2);
  x = offset(x, (width * scale) / WIDTH);
  y = offset(y, (height * scale) / HEIGHT);

  return {
    zoom, x, y, scale,
    left: WIDTH * (0.5 + x) - (width * scale) / 2,
    top: HEIGHT * (0.5 + y) - (height * scale) / 2,
  };
}
