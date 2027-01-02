import { beforeEach, describe, expect, it } from "vitest";
import { PostSettings } from "../../../app/javascript/lib/post_settings";

// The words are short here: each one is its key, and the locale file has the real ones.
const words = {
  settings: {
    default: "default", line: "%{network}: %{notes}",
    bluesky: { incomplete: "pick", no_quotes: "no quotes", nobody: "no replies", some: "%{who} can reply", who: { followers: "followers", mentioned: "mentions" } },
    mastodon: { locked: "locked", visibility: { unlisted: "unlisted", private: "private" }, quotes: { followers: "followers quote" } },
    threads: { instagram: "story", reply: { followers_only: "followers reply" }, review: "review", topic: "topic %{topic}" },
  },
};

describe("PostSettings", () => {
  let settings, boxes;

  const find = (name) => settings.fields.querySelector(`:not(input)[name='${name}']`);
  const set = (name, value) => {
    const control = find(name);
    if (typeof value === "boolean") control.checked = value;
    else control.value = value;
    settings.update();
  };
  const lines = () => [...settings.lines.children].map((line) => line.textContent);

  beforeEach(() => {
    const fields = document.createElement("div");
    fields.innerHTML = `
      <section data-network="bluesky">
        <wa-select name="settings[bluesky][reply]" data-default="anyone"></wa-select>
        <div data-settings-who>
          <wa-checkbox name="settings[bluesky][who][]" data-default="true"></wa-checkbox>
          <wa-checkbox name="settings[bluesky][who][]" data-default="false"></wa-checkbox>
          <p data-settings-who-error></p>
        </div>
        <input type="hidden" name="settings[bluesky][quotes]" value="0">
        <wa-switch name="settings[bluesky][quotes]" data-default="true"></wa-switch>
      </section>
      <section data-network="mastodon">
        <wa-select name="settings[mastodon][visibility]" data-default="public"></wa-select>
        <wa-select name="settings[mastodon][quotes]" data-default="public"></wa-select>
      </section>
      <section data-network="threads">
        <wa-select name="settings[threads][reply]" data-default="everyone"></wa-select>
        <wa-switch name="settings[threads][review]" data-default="false"></wa-switch>
        <wa-switch name="settings[threads][instagram]" data-default="false"></wa-switch>
        <wa-combobox name="topic" data-default=""></wa-combobox>
      </section>`;
    const [followers, mentioned] = fields.querySelectorAll("wa-checkbox");
    followers.value = "followers";
    mentioned.value = "mentioned";
    // A Web Awesome control has this property, and a plain element does not.
    fields.querySelector("[name='settings[mastodon][quotes]']").disabled = false;

    boxes = ["bluesky", "mastodon", "threads"].map((value) => {
      const box = document.createElement("div");
      box.innerHTML = `<span class="social-network__name">${value}</span>`;
      return Object.assign(box, { value, checked: true, disabled: false });
    });
    settings = new PostSettings({
      row: document.createElement("button"), lines: document.createElement("span"), fields, networks: () => boxes, words,
    });
    settings.reset();
    settings.update();
  });

  it("has one line for the defaults, and names only what differs after that", () => {
    expect(lines()).toEqual(["default"]);

    set("settings[bluesky][reply]", "some");
    set("settings[bluesky][quotes]", false);
    set("settings[threads][reply]", "followers_only");
    set("settings[threads][instagram]", true);
    set("topic", " Triathlon ");
    expect(lines()).toEqual(["bluesky: followers can reply, no quotes", "threads: followers reply, story, topic Triathlon"]);

    settings.reset();
    settings.update();
    expect(lines()).toEqual(["default"]);
  });

  it("shows the section of each ticked network, and no row when none is ticked", () => {
    set("settings[threads][review]", true);
    boxes[2].checked = false;
    boxes[1].disabled = true;
    settings.update();

    expect([...settings.fields.children].map((section) => section.hidden)).toEqual([false, true, true]);
    expect(lines()).toEqual(["default"]);

    boxes[0].checked = false;
    settings.update();
    expect(settings.row.hidden).toBe(true);
  });

  it("needs at least one choice for some people, while Bluesky is ticked", () => {
    set("settings[bluesky][reply]", "some");
    expect(settings.incomplete).toBe(false);

    settings.fields.querySelector("wa-checkbox").checked = false;
    settings.update();
    expect(settings.incomplete).toBe(true);
    expect(lines()).toEqual(["bluesky: pick"]);
    expect(settings.fields.querySelector("[data-settings-who-error]").hidden).toBe(false);

    boxes[0].checked = false;
    expect(settings.incomplete).toBe(false);
  });

  it("locks the quotes of a private post, and puts the choice back after that", () => {
    const quotes = find("settings[mastodon][quotes]");
    set("settings[mastodon][quotes]", "followers");

    set("settings[mastodon][visibility]", "private");
    expect(quotes).toMatchObject({ value: "nobody", disabled: true, hint: "locked" });
    expect(lines()).toEqual(["mastodon: private"]);

    set("settings[mastodon][visibility]", "unlisted");
    expect(quotes).toMatchObject({ value: "followers", disabled: false, hint: "" });
    expect(lines()).toEqual(["mastodon: unlisted, followers quote"]);
  });
});
