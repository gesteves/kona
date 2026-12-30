import { beforeEach, describe, expect, it, vi } from "vitest";
import ShareCardController from "../../../app/javascript/controllers/share_card_controller";
import { toast } from "../../../app/javascript/lib/toast";
import { answer, mount } from "../helpers";

vi.mock("../../../app/javascript/lib/toast", () => ({ toast: vi.fn() }));

const page = `
  <div data-controller="share-card" data-share-card-summary-url-value="/summary" data-share-card-failed-message="Failed"
       data-action="map-preview:render->share-card#loading">
    <textarea data-share-card-target="subtitle">Old</textarea>
    <button data-share-card-target="rewrite" data-action="share-card#rewrite"></button>
    <div data-share-card-target="preview" data-state="loading" data-format="story">
      <img src="/story" data-share-card-target="image" data-action="load->share-card#loaded error->share-card#failed">
      <button data-action="share-card#retry"></button>
      <form action="/share-cards/i1/post/story?old=1" data-share-card-target="compose"></form>
    </div>
    <div data-share-card-target="preview" data-state="loading" data-format="post" hidden>
      <img src="/post" data-share-card-target="image" data-action="load->share-card#loaded error->share-card#failed">
    </div>
  </div>`;

const states = () => [...document.querySelectorAll("[data-state]")].map((preview) => preview.dataset.state);

describe("share-card", () => {
  let element, controller, images;

  beforeEach(async () => {
    ({ element, controller } = await mount("share-card", ShareCardController, page));
    images = [...document.querySelectorAll("img")];
  });

  it("follows each image, and starts again at a new render", () => {
    images[0].dispatchEvent(new Event("load"));
    images[1].dispatchEvent(new Event("error"));
    expect(states()).toEqual(["ready", "failed"]);

    element.dispatchEvent(new CustomEvent("map-preview:render", { detail: { query: "a=1" } }));
    expect(states()).toEqual(["loading", "loading"]);
    expect(document.querySelectorAll("[data-map-off]").length).toBe(2);
    element.dispatchEvent(new CustomEvent("map-preview:render", { detail: { query: "a=1&settings[show_map]=0&settings[show_map]=1" } }));
    expect(document.querySelectorAll("[data-map-off]").length).toBe(0);
    element.dispatchEvent(new CustomEvent("map-preview:render", { detail: { query: "a=1" } }));
    // ⚠️ Without this, the social post gets the card from before the edit.
    expect(document.querySelector("form").action).toMatch(/\/share-cards\/i1\/post\/story\?a=1$/);
  });

  it("shows the card of the aspect ratio", () => {
    controller.selectFormat({ currentTarget: { value: "post" } });

    expect([...document.querySelectorAll("[data-format]")].map((preview) => preview.hidden)).toEqual([true, false]);
  });

  it("gives the map the style of the card", () => {
    document.querySelector("textarea").insertAdjacentHTML("afterend", '<input data-share-card-target="mapStyle" value="outdoors">');
    const group = document.createElement("div");
    group.innerHTML = '<i value="light" data-map-style="outdoors"></i><i value="dark" data-map-style="night"></i>';
    group.value = "dark";
    controller.selectStyle({ currentTarget: group });

    expect(document.querySelector("input").value).toBe("night");
    expect([...document.querySelectorAll("[data-format]")].map((preview) => preview.dataset.style)).toEqual(["dark", "dark"]);
  });

  it("shows only the controls that the stats format uses", () => {
    document.querySelector("textarea").insertAdjacentHTML("afterend", '<p data-share-card-target="cardOnly"></p><p data-share-card-target="limit"></p>');
    const [text, limit] = document.querySelectorAll("p");
    const state = () => [text.hidden, limit.dataset.choiceLimitUnlimitedValue];

    controller.selectFormat({ currentTarget: { value: "stats" } });
    expect(state()).toEqual([true, "true"]);
    controller.selectFormat({ currentTarget: { value: "post" } });
    expect(state()).toEqual([false, "false"]);
  });

  it("asks for one image again", () => {
    images.forEach((image) => image.dispatchEvent(new Event("error")));
    document.querySelector("[data-state] button").click();

    expect(states()).toEqual(["loading", "failed"]);
  });

  // ⚠️ Without the event, the images and the saved settings keep the old text.
  it("puts the new summary in the subtitle and tells the form", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => answer({ summary: "New" })));
    const input = vi.fn();
    element.addEventListener("input", input);
    await controller.rewrite();

    expect(document.querySelector("textarea").value).toBe("New");
    expect(input).toHaveBeenCalledOnce();
    expect(document.querySelector("[data-share-card-target=rewrite]").disabled).toBe(false);
  });

  it("keeps the subtitle and shows a message when the summary fails", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => answer({ error: "No" }, { ok: false })));
    await controller.rewrite();
    expect(toast).toHaveBeenLastCalledWith("No", "danger");

    vi.stubGlobal("fetch", vi.fn(async () => { throw new TypeError("offline"); }));
    await controller.rewrite();
    expect(toast).toHaveBeenLastCalledWith("Failed", "danger");
    expect(document.querySelector("textarea").value).toBe("Old");
  });
});
