import { beforeEach, describe, expect, it, vi } from "vitest";
import { PictureTiles } from "../../../app/javascript/lib/picture_tiles";
import { toast } from "../../../app/javascript/lib/toast";
import { answer, deferred, settle } from "../helpers";

vi.mock("../../../app/javascript/lib/toast", () => ({ toast: vi.fn() }));

const HTML = `
  <div id="page"><div id="tiles"></div></div>
  <template>
    <div class="tile">
      <input data-file-id><img data-file-image><span data-file-spinner hidden></span>
      <textarea data-file-alt></textarea><button data-file-generate disabled></button>
    </div>
  </template>`;

describe("PictureTiles", () => {
  let tiles, requests, changed;
  const file = new File([ "x" ], "a.png", { type: "image/png" });
  const all = () => [ ...document.querySelectorAll("#tiles .tile") ];
  const stored = { id: "abc", path: "/a.png", alt_path: "/alt/abc", caption: "" };

  beforeEach(() => {
    document.body.innerHTML = HTML;
    URL.createObjectURL = vi.fn(() => "blob:a");
    URL.revokeObjectURL = vi.fn();
    requests = [];
    vi.stubGlobal("fetch", vi.fn((url, { signal }) => {
      const request = { url, signal, ...deferred() };
      signal.addEventListener("abort", () => request.reject(new DOMException("", "AbortError")));
      requests.push(request);
      return request.promise;
    }));
    changed = vi.fn();
    tiles = new PictureTiles({
      element: document.getElementById("page"), name: "file", selector: ".tile", uploadingClass: "out",
      field: "file", changed, url: () => "/files", tiles: all,
      template: () => document.querySelector("template"), container: () => document.getElementById("tiles"),
      words: { upload_failed: "Refused.", upload_unreachable: "Unreachable.", alt_failed: "No alt." }
    });
  });

  it("shows a tile at once, and gives it the id of the answer", async () => {
    tiles.upload(file);
    expect(tiles.uploading).toBe(true);
    expect(all()[0].classList.contains("out")).toBe(true);

    requests[0].resolve(answer(stored));
    await settle();

    expect(tiles.uploading).toBe(false);
    expect(all()[0].querySelector("[data-file-id]").value).toBe("abc");
    expect(all()[0].classList.contains("out")).toBe(false);
  });

  it("removes the tile and shows the reason after a refusal", async () => {
    tiles.upload(file);
    requests[0].resolve(answer({ error: "Too large." }, { ok: false }));
    await settle();

    expect(all()).toEqual([]);
    expect(URL.revokeObjectURL).toHaveBeenCalledWith("blob:a");
    expect(toast).toHaveBeenCalledWith("Too large.", "danger");
  });

  it("removes the tile when the server cannot be reached", async () => {
    tiles.upload(file);
    requests[0].reject(new TypeError("Failed to fetch"));
    await settle();

    expect(all()).toEqual([]);
    expect(toast).toHaveBeenCalledWith("Unreachable.", "danger");
  });

  it("stops the upload of a tile that the owner removes, with no message", async () => {
    tiles.upload(file);
    tiles.drop(all()[0]);
    await settle();

    expect(requests[0].signal.aborted).toBe(true);
    expect(tiles.uploading).toBe(false);
    expect(changed).toHaveBeenCalledTimes(2);
    expect(toast).not.toHaveBeenCalled();
  });

  it("stops each request when the page goes away", async () => {
    tiles.upload(file);
    tiles.upload(file);
    requests[0].resolve(answer(stored));
    await settle();
    tiles.stop();
    await settle();

    // The second upload, and the alt text of the first one.
    expect(requests.map(({ url }) => url)).toEqual([ "/files", "/files", "/alt/abc" ]);
    expect(requests[1].signal.aborted && requests[2].signal.aborted).toBe(true);
    expect(toast).not.toHaveBeenCalled();
  });

  it("keeps the words that the owner typed while Claude wrote the alt text", async () => {
    tiles.upload(file);
    requests[0].resolve(answer(stored));
    await settle();
    const alt = all()[0].querySelector("textarea");
    alt.value = "My words";
    requests[1].resolve(answer({ alt: "Other words" }));
    await settle();

    expect(alt.value).toBe("My words");
  });
});
