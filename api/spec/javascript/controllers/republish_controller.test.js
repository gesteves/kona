import { beforeEach, expect, it, vi } from "vitest";
import RepublishController from "../../../app/javascript/controllers/republish_controller";
import { answer, mount, settle } from "../helpers";

const words = { now: "now", plain: "plain", unreachable: "unreachable", scheduled: { one: "in 1", other: "in %{count}" } };

let element, controller, stack;

beforeEach(async () => {
  // jsdom has no <wa-number-input>, thus a plain input takes its place.
  vi.spyOn(customElements, "whenDefined").mockResolvedValue();
  ({ element, controller } = await mount("republish", RepublishController, `
    <wa-page><div data-controller="republish" data-admin-i18n='${JSON.stringify(words)}'>
      <div data-republish-target="summary">
        <p data-republish-target="status" hidden></p>
        <button data-republish-target="trigger" data-action="click->republish#open"></button>
      </div>
      <form action="/republish" hidden data-republish-target="form" data-action="submit->republish#submit">
        <input name="minutes" value="0" min="0" max="60" step="5" data-republish-target="minutes" data-action="input->republish#relabel">
        <button type="submit" data-republish-target="label"></button>
        <button type="button" id="cancel" data-action="click->republish#cancel"></button>
      </form>
    </div></wa-page>
    <div id="notifications"></div>`));
  stack = document.getElementById("notifications");
  stack.create = vi.fn();
  element.closest("wa-page").hideNavigation = vi.fn();
});

const type = (value) => {
  controller.minutesTarget.value = value;
  controller.minutesTarget.dispatchEvent(new Event("input", { bubbles: true }));
  return controller.labelTarget.textContent;
};

it("says what each delay does", () => {
  expect(type("0")).toBe("now");
  expect(type("5")).toBe("in 5");
  for (const value of ["", "61", "-5", "7", "2.5"]) expect(type(value)).toBe("plain");
});

it("moves the focus into the form, and back to the trigger on Cancel", () => {
  controller.triggerTarget.click();
  expect(controller.summaryTarget.hidden).toBe(true);
  expect(controller.formTarget.hidden).toBe(false);
  expect(document.activeElement).toBe(controller.minutesTarget);

  type("10");
  document.getElementById("cancel").click();
  expect(controller.summaryTarget.hidden).toBe(false);
  expect(controller.formTarget.hidden).toBe(true);
  expect(document.activeElement).toBe(controller.triggerTarget);
  expect(controller.minutesTarget.value).toBe("0");
});

it("sends the delay that the owner picked, and shows the answer", async () => {
  const fetch = vi.fn().mockResolvedValue(answer({ message: "Republishing in 10 minutes." }));
  vi.stubGlobal("fetch", fetch);
  controller.triggerTarget.click();
  type("10");

  controller.formTarget.requestSubmit();
  await settle();

  expect(fetch.mock.calls[0][1].body.get("minutes")).toBe("10");
  expect(element.closest("wa-page").hideNavigation).toHaveBeenCalled();
  expect(stack.create).toHaveBeenCalledWith("Republishing in 10 minutes.", { variant: "success" });
  expect(controller.statusTarget.textContent).toBe("Republishing in 10 minutes.");
  expect(controller.statusTarget.hidden).toBe(false);
});

it("keeps the status line when the server refuses, or does not answer", async () => {
  controller.showStatus("Site published at 11:06 AM.");
  vi.stubGlobal("fetch", vi.fn().mockResolvedValueOnce(answer({ message: "no" }, { ok: false })).mockRejectedValueOnce(new Error()));

  for (const message of ["no", "unreachable"]) {
    controller.formTarget.requestSubmit();
    await settle();
    expect(stack.create).toHaveBeenLastCalledWith(message, { variant: "danger" });
  }
  expect(controller.statusTarget.textContent).toBe("Site published at 11:06 AM.");
});
