import { expect, it } from "vitest";
import ChoiceLimitController from "../../../app/javascript/controllers/choice_limit_controller";
import { mount } from "../helpers";

it("disables the other choices at the maximum, and enables them again below it", async () => {
  const { element } = await mount("choice-limit", ChoiceLimitController, `
    <div data-controller="choice-limit" data-choice-limit-max-value="2" data-action="change->choice-limit#update">
      ${'<input type="checkbox" data-choice-limit-target="choice">'.repeat(3)}
    </div>`);
  const choices = [...element.querySelectorAll("input")];
  const disabled = () => choices.map((choice) => choice.disabled);

  choices[0].click();
  expect(disabled()).toEqual([false, false, false]);
  choices[2].click();
  expect(disabled()).toEqual([false, true, false]);
  choices[0].click();
  expect(disabled()).toEqual([false, false, false]);
});
