import { beforeEach, describe, expect, it, vi } from "vitest";
import { PreviewPanel } from "../../../app/javascript/lib/preview_panel";
import { answer, deferred, settle } from "../helpers";

const words = { preview_empty: "nothing", preview_failed: "failed", preview_no_network: "pick one", preview_over: "%{length} of %{limit}", shared: { standard_site: "site" } };
const parts = ["icon", "name", "account", "topic", "text", "link", "photos", "card", "card-image", "card-kind", "card-title", "card-host", "count"];
const post = (text, more = {}) => ({ segments: [{ text }], length: 2, limit: 300, over: false, ...more });
const draft = (text) => ({
  networks: [{ key: "bluesky", name: "Bluesky", account: "@b", posts: [post(text)] }, { key: "threads", name: "Threads", account: "@t", posts: [post(text)] }],
});

describe("PreviewPanel", () => {
  let panel, boxes, body, empty, switcher;
  const shown = () => [...body.children].filter((group) => !group.hidden).map((group) => group.dataset.previewNetwork);

  beforeEach(() => {
    document.body.innerHTML = `
      <form></form><div id="body"></div><p id="empty"></p><i id="spinner" hidden></i>
      <div id="switcher"><wa-radio></wa-radio><wa-radio></wa-radio></div>
      <template id="group"><div class="social-preview__group"></div></template>
      <template id="row"><div class="preview-post">${parts.map((name) => `<b data-preview-${name} ${["card", "link", "topic", "photos", "count"].includes(name) ? "hidden" : ""}></b>`).join("")}</div></template>`;
    const get = (id) => document.getElementById(id);
    [body, empty, switcher] = ["body", "empty", "switcher"].map(get);
    switcher.value = "bluesky";
    boxes = ["bluesky", "threads"].map((value, index) => {
      switcher.children[index].value = value;
      return Object.assign(document.createElement("div"), { value, checked: true, disabled: false });
    });
    panel = new PreviewPanel({
      form: document.querySelector("form"), url: () => "/preview", body, empty, switcher, spinner: get("spinner"),
      groupTemplate: get("group"), rowTemplate: get("row"), networks: () => boxes, words,
    });
  });

  it("shows one network, and the next one when the owner unticks it", () => {
    panel.show(draft("Hi"));
    expect(shown()).toEqual(["bluesky"]);
    expect(body.querySelector("[data-preview-account]").textContent).toBe("@b");

    boxes[0].checked = false;
    panel.filter();
    expect(shown()).toEqual(["threads"]);
    expect(switcher.value).toBe("threads");
    expect(switcher.children[0]).toMatchObject({ hidden: true, disabled: true });

    boxes[1].disabled = true;
    panel.filter();
    expect(shown()).toEqual([]);
    expect(empty).toMatchObject({ hidden: false, textContent: "pick one" });
  });

  it("shows the count only for a post that is too long", () => {
    panel.show({ networks: [{ key: "bluesky", name: "Bluesky", posts: [post("a"), post("b", { length: 301, over: true })] }] });

    const counts = [...body.querySelectorAll("[data-preview-count]")];
    expect(counts.map((count) => count.hidden)).toEqual([true, false]);
    expect(counts[1].textContent).toBe("301 of 300");
  });

  it("keeps the old preview until the newest answer comes", async () => {
    panel.show(draft("old"));
    const answers = [deferred(), deferred()];
    const fetch = vi.fn().mockReturnValueOnce(answers[0].promise).mockReturnValueOnce(answers[1].promise);
    vi.stubGlobal("fetch", fetch);
    panel.load();
    panel.load();
    expect(body.textContent).toContain("old");

    answers[1].resolve(answer(draft("new")));
    await settle();
    answers[0].resolve(answer(draft("late")));
    await settle();
    expect(body.textContent).toContain("new");
    expect(body.textContent).not.toContain("late");
  });

  it("says why there is no preview", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => answer({}, { ok: false })));
    await panel.load();
    expect(empty).toMatchObject({ hidden: false, textContent: "failed" });

    panel.show(draft("Hi"));
    panel.clear();
    expect(empty).toMatchObject({ hidden: false, textContent: "nothing" });
    expect(body.children).toHaveLength(0);
  });
});
