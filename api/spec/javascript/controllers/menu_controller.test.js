import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import MenuController from "../../../app/javascript/controllers/menu_controller";

let application;

async function mount() {
  document.body.innerHTML = `
    <div id="menu" data-controller="menu" data-action="wa-select->menu#select"></div>
    <form id="now"></form>
    <div id="cancel"></div>`;
  application = Application.start();
  application.register("menu", MenuController);
  await new Promise((resolve) => setTimeout(resolve));
}

function select(value) {
  document.getElementById("menu").dispatchEvent(new CustomEvent("wa-select", { detail: { item: { value } } }));
}

describe("menu controller", () => {
  afterEach(() => application.stop());

  it("submits the form that an entry names", async () => {
    await mount();
    const form = document.getElementById("now");
    form.requestSubmit = vi.fn();

    select("now");

    expect(form.requestSubmit).toHaveBeenCalledOnce();
  });

  it("opens the dialog that an entry names, and submits nothing", async () => {
    await mount();
    const form = document.getElementById("now");
    form.requestSubmit = vi.fn();

    select("cancel");

    expect(document.getElementById("cancel").open).toBe(true);
    expect(form.requestSubmit).not.toHaveBeenCalled();
  });

  it("does nothing for an id that is not on the page", async () => {
    await mount();

    expect(() => select("gone")).not.toThrow();
  });
});
