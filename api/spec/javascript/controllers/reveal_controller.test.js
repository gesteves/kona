import { expect, it } from "vitest";
import RevealController from "../../../app/javascript/controllers/reveal_controller";
import { mount } from "../helpers";

const HTML = `
  <div data-controller="reveal">
    <button data-reveal-target="open"></button>
    <form data-reveal-target="content" hidden><wa-input tabindex="0"></wa-input></form>
  </div>`;

it("moves the focus into the form, and back to the button", async () => {
  const { controller } = await mount("reveal", RevealController, HTML);

  await controller.open();
  expect(controller.contentTarget.hidden).toBe(false);
  expect(controller.openTarget.hidden).toBe(true);
  expect(document.activeElement.localName).toBe("wa-input");

  controller.close();
  expect(controller.contentTarget.hidden).toBe(true);
  expect(document.activeElement).toBe(controller.openTarget);
});
