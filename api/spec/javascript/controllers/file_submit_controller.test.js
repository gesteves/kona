import { expect, it, vi } from "vitest";
import FileSubmitController from "../../../app/javascript/controllers/file_submit_controller";
import { deferred, mount } from "../helpers";

const HTML = `
  <form data-controller="file-submit">
    <div data-file-submit-target="input"></div><p data-file-submit-target="progress" hidden></p>
  </form>`;

it("submits the picked files, and then turns the picker off", async () => {
  const { element, controller } = await mount("file-submit", FileSubmitController, HTML);
  // ⚠️ A picker that is off at the submit sends no files.
  element.requestSubmit = vi.fn(() => expect(controller.inputTarget.disabled).toBeFalsy());

  controller.inputTarget.files = [];
  await controller.submit();
  expect(element.requestSubmit).not.toHaveBeenCalled();

  controller.inputTarget.files = [ {} ];
  const update = deferred();
  controller.inputTarget.updateComplete = update.promise;
  const submitted = controller.submit();
  expect(element.requestSubmit).not.toHaveBeenCalled();
  update.resolve();
  await submitted;
  expect(element.requestSubmit).toHaveBeenCalledOnce();
  expect(controller.inputTarget.disabled).toBe(true);
  expect(controller.progressTarget.hidden).toBe(false);
});
