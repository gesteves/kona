import { beforeEach, describe, expect, it, vi } from "vitest";
import CardChoicesController from "../../../app/javascript/controllers/card_choices_controller";
import { mount } from "../helpers";

const words = { moved: "%{name} is %{position}", reorder: "Move %{name}, %{position} of %{count}" };
const row = (name, on) => `
  <li data-card-choices-target="row" data-name="${name}">
    <button ${on ? "" : "hidden"} data-action="keydown->card-choices#key pointerdown->card-choices#grab"><span data-grip-label></span></button>
    <input type="checkbox" name="stats[]" value="${name}" ${on ? "checked" : ""}>
  </li>`;
const page = (rows, unlimited = false) => `
  <div data-controller="card-choices" data-card-choices-max-value="2" data-card-choices-unlimited-value="${unlimited}"
       data-action="change->card-choices#update" data-admin-i18n='${JSON.stringify(words)}'>
    <span data-card-choices-target="limitHint"></span><span data-card-choices-target="unlimitedHint" hidden></span>
    <ul data-card-choices-target="list">${rows}</ul>
    <p data-card-choices-target="notice"></p>
  </div>`;

const boxes = () => [...document.querySelectorAll("input")];
const order = () => boxes().map((box) => box.value + (box.checked ? "+" : "")).join(" ");
const box = (name) => boxes().find((candidate) => candidate.value === name);
const grip = (name) => box(name).closest("li").querySelector("button");
const press = (name, key) => grip(name).dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true }));

describe("card-choices", () => {
  let element, controller, input;

  beforeEach(async () => {
    ({ element, controller } = await mount("card-choices", CardChoicesController, page(row("a", true) + row("b") + row("c") + row("d"))));
    input = vi.fn();
    element.addEventListener("input", input);
  });

  it("puts a row that goes on after the others, and disables the rest at the maximum", () => {
    box("c").click();
    expect(order()).toBe("a+ c+ b d");
    expect(boxes().map((candidate) => candidate.disabled)).toEqual([false, false, true, true]);
    expect(grip("c").hidden).toBe(false);
    expect(grip("c").textContent).toBe("Move c, 2 of 2");
    expect(document.activeElement).toBe(box("c"));
  });

  it("puts a row that goes off back in its place", () => {
    box("d").click();
    box("a").click();
    expect(order()).toBe("d+ a b c");
    expect(boxes().some((candidate) => candidate.disabled)).toBe(false);
    expect(grip("a").hidden).toBe(true);
  });

  it("moves a row with the arrow keys, keeps the focus, and tells the form and a screen reader", () => {
    box("b").click();
    input.mockClear();
    grip("a").focus();
    press("a", "ArrowDown");

    expect(order()).toBe("b+ a+ c d");
    expect(document.activeElement).toBe(grip("a"));
    expect(input).toHaveBeenCalledOnce();
    expect(document.querySelector("p").textContent).toBe("a is 2");

    // The next row is off, thus there is no place below.
    press("a", "ArrowDown");
    expect(order()).toBe("b+ a+ c d");
    expect(input).toHaveBeenCalledOnce();
  });

  it("moves a row with the pointer, and tells the form at the end only", () => {
    box("b").click();
    input.mockClear();
    boxes().forEach((candidate) => {
      const item = candidate.closest("li");
      item.getBoundingClientRect = () => ({ top: [...item.parentElement.children].indexOf(item) * 50, height: 50 });
    });
    const handle = grip("b");
    handle.setPointerCapture = vi.fn();
    controller.grab({ button: 0, pointerId: 1, currentTarget: handle });
    controller.drag({ clientY: 40 });
    expect(order()).toBe("a+ b+ c d");
    controller.drag({ clientY: 20 });
    expect(order()).toBe("b+ a+ c d");
    expect(input).not.toHaveBeenCalled();
    controller.drop();
    expect(input).toHaveBeenCalledOnce();
  });

  it("stops the maximum, and keeps the first rows when it starts again", async () => {
    const change = async (value) => {
      element.dataset.cardChoicesUnlimitedValue = value;
      await new Promise((resolve) => setTimeout(resolve));
    };
    await change(true);
    ["d", "b"].forEach((name) => box(name).click());
    expect(order()).toBe("a+ d+ b+ c");
    expect([...document.querySelectorAll("span:not([data-grip-label])")].map((hint) => hint.hidden)).toEqual([true, false]);

    await change(false);
    expect(order()).toBe("a+ d+ b c");
    expect(box("b").disabled).toBe(true);
  });
});
