import { beforeEach, describe, expect, it, vi } from "vitest";
import StoryFrameController from "../../../app/javascript/controllers/story_frame_controller";
import { mount } from "../helpers";

const page = `
  <div data-controller="story-frame">
    ${["zoom", "x", "y"].map((name) => `<input type="hidden" data-story-frame-target="${name}">`).join("")}
    <div data-story-frame-target="frame">
      <canvas data-story-frame-target="backdrop"></canvas>
      <img data-story-frame-target="image">
      <div tabindex="0" data-story-frame-target="handle"></div>
    </div>
    <div data-story-frame-target="framing"></div>
  </div>`;

describe("story-frame", () => {
  let controller;

  beforeEach(async () => {
    vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue({ drawImage: vi.fn() });
    ({ controller } = await mount("story-frame", StoryFrameController, page));
    controller.frameTarget.getBoundingClientRect = () => ({ left: 0, top: 0, width: 90, height: 160 });
    controller.handleTarget.setPointerCapture = vi.fn();
  });

  const load = (width, height) => {
    Object.defineProperty(controller.imageTarget, "naturalWidth", { value: width, configurable: true });
    Object.defineProperty(controller.imageTarget, "naturalHeight", { value: height, configurable: true });
    controller.loaded();
  };
  const pointer = (clientX, clientY, options = {}) => ({ button: 0, pointerId: 1, pointerType: "mouse", clientX, clientY, ...options });

  it("starts a tall photo with Fill and a wide or square one with Fit", () => {
    load(3000, 4000);
    expect(controller.framingTarget.value).toBe("fill");
    expect(controller.view.zoom).toBeCloseTo(4 / 3, 4);

    for (const size of [[4000, 3000], [1000, 1000]]) {
      controller.zoomTarget.value = "";
      load(...size);
      expect(controller.framingTarget.value).toBe("fit");
      expect(controller.view.zoom).toBe(1);
    }
  });

  it("keeps the framing when the stored copy of the photo loads", () => {
    load(1000, 1000);
    controller.zoomBy(1.5);
    const view = controller.view;
    load(1000, 1000);

    expect(controller.view).toEqual(view);
  });

  it("moves the photo with the pointer, and stops at the edge", () => {
    load(1000, 1000);
    controller.grab(pointer(10, 10));
    controller.drag(pointer(10, 26));
    expect(controller.view).toEqual({ zoom: 1, x: 0, y: 0.1 });

    controller.drag(pointer(10, 900));
    expect(controller.view.y).toBeCloseTo((1 - 1080 / 1920) / 2, 4);
  });

  it("lets a finger move the photo only after a tap selects it", () => {
    load(1000, 1000);
    controller.grab(pointer(0, 0, { pointerType: "touch" }));
    expect(controller.pointers.size).toBe(0);

    controller.handleTarget.focus();
    controller.grab(pointer(0, 0, { pointerType: "touch" }));
    expect(controller.pointers.size).toBe(1);
  });

  it("zooms with two pointers, and with a wheel that keeps its point in place", () => {
    load(1000, 1000);
    controller.grab(pointer(40, 80));
    controller.grab(pointer(50, 80, { pointerId: 2 }));
    controller.drag(pointer(60, 80, { pointerId: 2 }));
    expect(controller.view.zoom).toBeCloseTo(2, 4);

    controller.show({ zoom: 2, x: 0, y: 0 });
    controller.wheel({ ctrlKey: true, deltaY: -20, clientX: 90, clientY: 80, preventDefault: vi.fn() });
    const { zoom, x } = controller.view;
    expect(0.5 - (0.5 - x)).toBeCloseTo(0.5 - 0.5 * (zoom / 2), 4);
  });

  it("goes to Fit and Fill from the buttons, and to the center", () => {
    load(4000, 3000);
    controller.framingTarget.value = "fill";
    controller.fitOrFill();
    controller.move(0.3, 0);
    expect(controller.view.zoom).toBeCloseTo((1920 / 3000) / (1080 / 4000), 4);

    controller.framingTarget.value = "fit";
    controller.fitOrFill();
    expect(controller.view).toEqual({ zoom: 1, x: 0, y: 0 });
  });
});
