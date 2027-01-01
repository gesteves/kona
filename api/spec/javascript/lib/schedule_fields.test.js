import { beforeEach, describe, expect, it } from "vitest";
import { ScheduleFields } from "../../../app/javascript/lib/schedule_fields";

describe("ScheduleFields", () => {
  let controller, fields;

  beforeEach(() => {
    const input = (value = "") => Object.assign(document.createElement("input"), { value });
    controller = {
      scheduleTarget: input("1"), scheduleFieldsTarget: input(), timeZoneTarget: input(),
      dateTarget: input("2001-01-01"), timeTarget: input("01:00"),
    };
    fields = new ScheduleFields(controller, {});
  });

  it("writes the moment of an edit one time, in the zone of the browser", () => {
    controller.dateTarget.dataset.at = "2999-03-04T17:05:00Z";
    fields.fill();

    expect(fields.at.toISOString()).toBe("2999-03-04T17:05:00.000Z");
    expect(controller.dateTarget.dataset.at).toBeUndefined();

    controller.timeTarget.value = "02:00";
    fields.fill();
    expect(controller.timeTarget.value).toBe("02:00");
  });

  it("keeps the fields of a new post", () => {
    fields.fill();

    expect(controller.dateTarget.value).toBe("2001-01-01");
  });

  it("shows the fields, and needs them, for Later only", () => {
    fields.toggle();
    expect(controller.scheduleFieldsTarget.hidden).toBe(false);
    expect(controller.dateTarget.required).toBe(true);

    controller.scheduleTarget.value = "0";
    fields.toggle();
    expect(controller.scheduleFieldsTarget.hidden).toBe(true);
    expect(controller.dateTarget.required).toBe(false);
  });
});
