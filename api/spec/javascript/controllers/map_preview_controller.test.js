import { expect, it, vi } from "vitest";
import MapPreviewController from "../../../app/javascript/controllers/map_preview_controller";
import { answer, mount } from "../helpers";

// ⚠️ Without this header, an expired session gives a redirect, and the save reads the login page
// as a success.
it("asks for JSON when it saves the settings", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => answer({})));
  const { controller } = await mount("map-preview", MapPreviewController, `
    <div data-controller="map-preview" data-map-preview-save-url-value="/share-cards/i1/course-map">
      <form data-map-preview-target="form"><input name="padding" value="5"></form>
    </div>`);
  controller.update();

  expect(fetch).toHaveBeenCalledWith("/share-cards/i1/course-map", expect.objectContaining({
    headers: expect.objectContaining({ Accept: "application/json" }),
    body: "padding=5&_method=patch"
  }));
});
