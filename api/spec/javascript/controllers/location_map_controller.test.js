import { beforeEach, describe, expect, it, vi } from "vitest";
import LocationMapController from "../../../app/javascript/controllers/location_map_controller";
import { answer, deferred, mount, settle } from "../helpers";

const HTML = `
  <div data-controller="location-map" data-location-map-latitude-value="1" data-location-map-longitude-value="2"
       data-location-map-save-url-value="/location" data-location-map-lookup-url-value="/location/lookup">
    <h2 data-location-map-target="place">Stored</h2>
    <p data-location-map-target="status"></p>
    <input data-location-map-target="address" value="Kona">
    <div data-location-map-target="actions" hidden><button data-location-map-target="save"></button></div>
    <button data-location-map-target="race" data-latitude="19" data-longitude="-155"><span data-selected hidden></span></button>
  </div>`;

describe("location-map", () => {
  let controller, requests, place;

  // There is no Mapbox token, thus there is no map. The page must work with none.
  beforeEach(async () => {
    requests = [];
    vi.stubGlobal("fetch", vi.fn((url) => {
      const request = { url, ...deferred() };
      requests.push(request);
      return request.promise;
    }));
    ({ controller } = await mount("location-map", LocationMapController, HTML));
    place = document.querySelector("h2");
  });

  it("stages the result of a search", async () => {
    controller.search(new Event("submit"));
    requests[0].resolve(answer({ latitude: 19, longitude: -155, place: "Kona" }));
    await settle();

    expect(controller.staged).toEqual([ 19, -155 ]);
    expect(place.textContent).toBe("Kona");
    expect(controller.actionsTarget.hidden).toBe(false);
    expect(document.querySelector("[data-selected]").hidden).toBe(false);
  });

  it("removes the mark of a race and the buttons after an undo", async () => {
    controller.stage(19, -155, { place: "Kona" });
    controller.undo();

    expect(place.textContent).toBe("Stored");
    expect(controller.actionsTarget.hidden).toBe(true);
    expect(document.querySelector("[data-selected]").hidden).toBe(true);
  });

  it("ignores a search that ends after a move of the pin", async () => {
    controller.search(new Event("submit"));
    controller.stage(5, 6);
    requests[0].resolve(answer({ latitude: 19, longitude: -155, place: "Kona" }));
    await settle();

    expect(controller.staged).toEqual([ 5, 6 ]);
  });

  it("names the saved place when the pin did not move", async () => {
    controller.stage(5, 6, { place: "Staged" });
    controller.save();
    requests[0].resolve(answer({ place: "Saved" }));
    await settle();

    expect(place.textContent).toBe("Saved");
    expect(controller.actionsTarget.hidden).toBe(true);
  });

  it("keeps the name of the new pin when a save ends after a move", async () => {
    controller.stage(5, 6, { place: "First" });
    controller.save();
    controller.stage(7, 8, { place: "Second" });
    requests[0].resolve(answer({ place: "First, saved" }));
    await settle();

    expect(place.textContent).toBe("Second");
    expect(controller.storedPlace).toBe("First, saved");
    expect(controller.actionsTarget.hidden).toBe(false);
  });
});
