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

it("stops the maximum, and keeps the first choices when it starts again", async () => {
  const { element } = await mount("choice-limit", ChoiceLimitController, `
    <div data-controller="choice-limit" data-choice-limit-max-value="2" data-choice-limit-unlimited-value="true">
      <p data-choice-limit-target="hint" hidden></p>
      ${'<input type="checkbox" data-choice-limit-target="choice" checked>'.repeat(3)}
    </div>`);
  const choices = [...element.querySelectorAll("input")];
  const change = async (value) => {
    element.dataset.choiceLimitUnlimitedValue = value;
    await new Promise((resolve) => setTimeout(resolve));
    return [choices.map((choice) => choice.checked), choices.map((choice) => choice.disabled), element.querySelector("p").hidden];
  };

  expect(choices.every((choice) => choice.checked)).toBe(true);
  expect(await change(false)).toEqual([[true, true, false], [false, false, true], false]);
  expect(await change(true)).toEqual([[true, true, false], [false, false, false], true]);
});
