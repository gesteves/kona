import { beforeEach, describe, expect, it } from "vitest";
import ActivityFilterController from "../../../app/javascript/controllers/activity_filter_controller";
import { mount } from "../helpers";

const row = (filter) => `<li data-activity-filter-target="row" data-filter="${filter}"><wa-button tabindex="0"></wa-button></li>`;

describe("activity-filter", () => {
  let controller, filter;
  const shown = () => [...document.querySelectorAll("li:not([hidden])")].map((item) => item.dataset.filter);
  const empty = () => !document.querySelector("p").hidden;
  const select = (value) => {
    filter.value = value;
    controller.update();
  };

  beforeEach(async () => {
    ({ controller } = await mount("activity-filter", ActivityFilterController, `
      <div data-controller="activity-filter">
        <input data-activity-filter-target="filter" value="all">
        <p data-activity-filter-target="empty" hidden></p>
        <div data-activity-filter-target="frame"><ul>${row("rides")}${row("runs")}</ul><section></section></div>
      </div>`));
    filter = document.querySelector("input");
  });

  it("shows the activities of one sport, and says so when there are none", () => {
    expect([shown(), empty()]).toEqual([["rides", "runs"], false]);
    select("runs");
    expect([shown(), empty()]).toEqual([["runs"], false]);
    // Turbo keeps the attributes only.
    expect(filter.getAttribute("value")).toBe("runs");
    select("swims");
    expect([shown(), empty()]).toEqual([[], true]);
  });

  it("filters the older activities, and moves the focus to the first one", async () => {
    select("runs");
    const older = document.querySelector("section");
    older.innerHTML = row("rides") + row("runs");
    await new Promise((resolve) => setTimeout(resolve));
    expect(shown()).toEqual(["runs", "runs"]);

    controller.loaded({ target: older });
    expect(document.activeElement).toBe(older.querySelector("li:not([hidden]) wa-button"));
  });
});
