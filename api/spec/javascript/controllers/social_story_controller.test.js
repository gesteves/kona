import { beforeEach, describe, expect, it, vi } from "vitest";
import SocialStoryController from "../../../app/javascript/controllers/social_story_controller";
import SocialTypeController from "../../../app/javascript/controllers/social_type_controller";
import { toast } from "../../../app/javascript/lib/toast";
import { answer, mount, settle } from "../helpers";

vi.mock("../../../app/javascript/lib/toast", () => ({ toast: vi.fn() }));

const words = {
  post_now: "now", incomplete: "incomplete", scheduled: "later", too_many_photos: "max %{limit}",
  count: "%{count}/%{limit}", summary: { one: "one story", other: "%{count} stories" }, summary_empty: "add one",
  summary_comment: { one: "one and one", other: "%{count} and one" }, summary_comments: "%{count} and %{comments}",
  confirm_title: { one: "one", other: "%{count} photos" }, confirm_text: { one: "to %{account}", other: "all to %{account}" },
};
const photo = (id = "") => `
  <div data-social-story-target="photo">
    <input type="hidden" value="${id}" data-photo-id>
    <a href="#" class="story-photo__grip"></a><a href="#" class="story-photo__remove"></a>
    <img data-photo-image><i data-photo-spinner hidden></i>
    <textarea data-social-story-target="comment" data-action="input->social-story#validate"></textarea>
  </div>`;
const target = (name, tag = "div") => `<${tag} data-social-story-target="${name}"></${tag}>`;
const page = `
  <form data-controller="social-story" data-admin-i18n='${JSON.stringify(words)}' data-action="submit->social-story#submit"
        data-social-story-max-value="3" data-social-story-account-value="@me" data-social-story-upload-url-value="/up">
    ${target("fileInput")}<div data-social-story-target="photos">${photo("a")}${photo("b")}</div>
    <template data-social-story-target="template">${photo()}</template>
    ${["submit", "label", "summary", "count", "dialog", "dialogText", "schedule", "scheduleFields", "date", "time"].map((name) => target(name)).join("")}
    ${target("timeZone", "input")}
  </form>`;

describe("social-story", () => {
  let controller, element;

  beforeEach(async () => {
    for (const tag of ["wa-radio-group", "wa-date-input", "wa-time-input", "wa-file-input", "wa-textarea"]) {
      if (!customElements.get(tag)) customElements.define(tag, class extends HTMLElement {});
    }
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: () => "blob:x", revokeObjectURL: vi.fn() }));
    ({ controller, element } = await mount("social-story", SocialStoryController, page));
    controller.scheduleTarget.value = "0";
    await settle();
  });

  const ids = () => controller.photoTargets.map((tile) => tile.querySelector("input").value);
  const press = (tile, key) => controller.moveByKey({ key, target: tile.querySelector(".story-photo__grip"), preventDefault: vi.fn() });
  const submit = () => {
    const event = new Event("submit", { cancelable: true });
    element.dispatchEvent(event);
    return !event.defaultPrevented;
  };

  it("moves a photo with the arrow keys", () => {
    press(controller.photoTargets[0], "ArrowRight");

    expect(ids()).toEqual(["b", "a"]);
    expect(document.activeElement).toBe(controller.photoTargets[1].querySelector(".story-photo__grip"));
  });

  it("turns the submit off with no photo, and during an upload", async () => {
    let respond;
    vi.stubGlobal("fetch", vi.fn(() => new Promise((resolve) => { respond = resolve; })));
    controller.fileInputTarget.files = [new File(["x"], "1.jpg"), new File(["x"], "2.jpg")];
    controller.filesPicked();

    expect(toast).toHaveBeenCalledWith("max 3", "warning");
    expect(controller.photoTargets).toHaveLength(3);
    expect(controller.submitTarget.disabled).toBe(true);
    expect(controller.fileInputTarget).toMatchObject({ disabled: true, hidden: true });
    expect(controller.countTarget.textContent).toBe("3/3");
    expect(controller.summaryTarget.textContent).toBe("3 stories");

    respond(answer({ id: "c", path: "/c" }));
    await settle();
    expect(ids()).toEqual(["a", "b", "c"]);
    expect(controller.submitTarget.disabled).toBe(false);

    while (controller.photoTargets.length) {
      controller.remove({ target: controller.photoTargets[0].querySelector(".story-photo__remove") });
    }
    expect(controller.submitTarget.disabled).toBe(true);
    expect(controller.summaryTarget.textContent).toBe("add one");
  });

  it("counts the comments in the summary", () => {
    const write = (index, value) => {
      controller.commentTargets[index].value = value;
      controller.commentTargets[index].dispatchEvent(new Event("input"));
    };
    write(0, "hi");
    write(1, " ");
    expect(controller.summaryTarget.textContent).toBe("2 and one");

    write(1, "bye");
    expect(controller.summaryTarget.textContent).toBe("2 and 2");

    controller.remove({ target: controller.photoTargets[0].querySelector(".story-photo__remove") });
    expect(controller.summaryTarget.textContent).toBe("one and one");
  });

  it("asks before it posts now, and posts after the confirmation", () => {
    element.requestSubmit = vi.fn(submit);
    expect(submit()).toBe(false);
    expect(controller.dialogTarget).toMatchObject({ open: true, label: "2 photos" });
    expect(controller.dialogTextTarget.textContent).toBe("all to @me");

    controller.confirm();
    expect(element.requestSubmit).toHaveReturnedWith(true);
    expect(controller.dialogTarget.open).toBe(false);
    expect(controller.submitTarget.loading).toBe(true);
  });

  it("does not ask for a story in the schedule", () => {
    controller.scheduleTarget.value = "1";
    controller.toggleSchedule();
    expect(controller.submitTarget.disabled).toBe(true);

    controller.dateTarget.value = "2999-01-01";
    controller.timeTarget.value = "09:00";
    controller.validate();
    expect(controller.labelTarget.textContent).toBe("later");
    expect(submit()).toBe(true);
  });
});

describe("social-type", () => {
  it("shows one form and hides the other", async () => {
    const { controller } = await mount("social-type", SocialTypeController, `
      <div data-controller="social-type">
        <div data-social-type-target="form" data-type="post"></div>
        <div data-social-type-target="form" data-type="story" hidden></div>
      </div>`);
    controller.select({ currentTarget: { value: "story" } });

    expect(controller.formTargets.map((form) => form.hidden)).toEqual([true, false]);
  });
});
