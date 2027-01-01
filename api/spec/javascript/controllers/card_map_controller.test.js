import { beforeEach, describe, expect, it, vi } from "vitest";
import CardMapController from "../../../app/javascript/controllers/card_map_controller";
import { mount } from "../helpers";

const field = (name) => `<input type="hidden" form="form" name="settings[story_${name}]" value="0.0" data-card-map-target="${name}">`;
const page = `
  <form id="form"></form>
  <div data-controller="card-map" data-card-map-url-value="/map/story" data-card-map-top-value="250"
       data-card-map-bleed-x-value="540" data-card-map-bleed-y-value="500"
       data-action="share-card:reset@window->card-map#reset">
    <img src="/story" data-card-map-target="card">
    <div data-card-map-target="map">
      <div data-card-map-target="layer" hidden></div>
      <div tabindex="0" data-card-map-target="handle"></div>
      ${field("zoom")}${field("x")}${field("y")}
    </div>
  </div>`;

describe("card-map", () => {
  let controller, input;

  beforeEach(async () => {
    vi.stubGlobal("ResizeObserver", class { observe() {} disconnect() {} });
    ({ controller } = await mount("card-map", CardMapController, page));
    // Half the size of the card.
    vi.spyOn(controller.mapTarget, "clientWidth", "get").mockReturnValue(540);
    vi.spyOn(controller.mapTarget, "clientHeight", "get").mockReturnValue(414);
    controller.handleTarget.setPointerCapture = vi.fn();
    input = vi.fn();
    document.querySelector("form").addEventListener("input", input);
  });

  const pointer = (clientX, clientY, options = {}) => ({ button: 0, pointerId: 1, pointerType: "mouse", clientX, clientY, ...options });

  it("moves the map by the pixels of the card, and tells the form one time at the end", () => {
    controller.grab(pointer(100, 100));
    controller.drag(pointer(110, 95));
    controller.drag(pointer(120, 90));
    expect(controller.view).toEqual({ zoom: 0, x: 40, y: -20 });
    expect(input).not.toHaveBeenCalled();

    controller.drop(pointer(120, 90));
    expect(input).toHaveBeenCalledOnce();
    expect(controller.layerTarget.hidden).toBe(false);
  });

  it("puts a layer with more pixels at the same size on the page", () => {
    const image = document.createElement("img");
    Object.defineProperties(image, { naturalWidth: { value: 3240 }, naturalHeight: { value: 2715 } });
    controller.layer = { image, view: controller.view };
    controller.draw();

    expect(controller.mapHeight).toBe(810);
    expect(image.style.width).toBe("1080px");
  });

  it("does nothing for a click with no move", () => {
    controller.grab(pointer(1, 1));
    controller.drop(pointer(1, 1));

    expect(input).not.toHaveBeenCalled();
  });

  // ⚠️ Without this, a finger on the map could not scroll the page.
  it("lets a finger move the map only after a tap selects it", () => {
    controller.grab(pointer(0, 0, { pointerType: "touch" }));
    expect(controller.pointers.size).toBe(0);

    controller.handleTarget.focus();
    controller.grab(pointer(0, 0, { pointerType: "touch" }));
    expect(controller.pointers.size).toBe(1);
  });

  it("lets a finger move the map at once in the full size of a phone", () => {
    document.body.toggleAttribute("data-full", true);
    controller.grab(pointer(0, 0, { pointerType: "touch" }));
    document.body.removeAttribute("data-full");
    expect(controller.pointers.size).toBe(1);
  });

  it("zooms and moves with two fingers, and tells the form after the last one", () => {
    // The anchor of the zoom is at (270, 269.5) on the screen.
    controller.grab(pointer(220, 269.5));
    controller.grab(pointer(320, 269.5, { pointerId: 2 }));
    controller.drag(pointer(170, 269.5));
    controller.drag(pointer(370, 269.5, { pointerId: 2 }));
    expect(controller.view).toEqual({ zoom: 1, x: 0, y: 0 });

    controller.drop(pointer(170, 269.5));
    expect(input).not.toHaveBeenCalled();
    controller.drop(pointer(370, 269.5, { pointerId: 2 }));
    expect(input).toHaveBeenCalledOnce();
  });

  it("moves by the same pixels at each zoom", () => {
    controller.show({ zoom: 1, x: 0, y: 0 });
    controller.key(new KeyboardEvent("keydown", { key: "ArrowRight" }));
    controller.key(new KeyboardEvent("keydown", { key: "ArrowUp", shiftKey: true }));

    expect(controller.view).toEqual({ zoom: 1, x: 2, y: -20 });
  });

  it("keeps the point below the pointer in place when it zooms", () => {
    controller.show({ zoom: 0, x: 30, y: 0 });
    controller.zoomBy(1, 200, 0);

    // The point is 170 from the center of the route at zoom 0, thus 340 at zoom 1.
    expect((170 + controller.view.x) * 2).toBe(200);
  });

  it("stays in the limits, and goes back to the start", () => {
    controller.zoomBy(9);
    expect(controller.view.zoom).toBe(2);

    window.dispatchEvent(new CustomEvent("share-card:reset"));
    expect(controller.view).toEqual({ zoom: 0, x: 0, y: 0 });
    expect(input).toHaveBeenCalledOnce();
  });

  it("keeps the layer until the image of the last position is there", () => {
    controller.show({ zoom: 0, x: 10, y: 0 });
    controller.cardTarget.src = "/story?settings[story_x]=5";
    controller.settled();
    expect(controller.layerTarget.hidden).toBe(false);

    controller.cardTarget.src = "/story?settings[story_x]=10";
    controller.settled();
    expect(controller.layerTarget.hidden).toBe(true);
  });
});
