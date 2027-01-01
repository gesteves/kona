import { beforeEach, describe, expect, it, vi } from "vitest";
import CardEditorController from "../../../app/javascript/controllers/card_editor_controller";
import { mount } from "../helpers";

describe("card-editor", () => {
  let element, controller, phone;
  const tabs = () => document.querySelector("[data-card-editor-target=tabs]");
  const start = async (matches) => {
    phone = { matches, addEventListener: vi.fn(), removeEventListener: vi.fn() };
    vi.stubGlobal("matchMedia", () => phone);
    ({ element, controller } = await mount("card-editor", CardEditorController, `
      <div data-controller="card-editor">
        <div data-card-editor-target="tabs"></div><button data-card-editor-target="formatTab"></button>
        <button data-card-editor-target="open"></button><button data-card-editor-target="done"></button>
      </div>`));
  };

  beforeEach(() => start(true));

  it("has the tab of the formats on a phone only", async () => {
    expect([tabs().active, controller.formatTabTarget.disabled]).toEqual(["format", false]);
    phone.matches = false;
    controller.layout();
    expect([tabs().active, controller.formatTabTarget.disabled]).toEqual(["stats", true]);
  });

  it("opens the full size of the card, and gives the focus back", () => {
    controller.open();
    expect([element.hasAttribute("data-full"), document.activeElement]).toEqual([true, controller.doneTarget]);
    controller.close();
    expect([element.hasAttribute("data-full"), document.activeElement]).toEqual([false, controller.openTarget]);
  });
});
