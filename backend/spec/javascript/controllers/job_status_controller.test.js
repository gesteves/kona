import { beforeEach, describe, expect, it, vi } from "vitest";
import { visit } from "@hotwired/turbo";
import JobStatusController from "../../../app/javascript/controllers/job_status_controller";
import { answer, mount } from "../helpers";

vi.mock("@hotwired/turbo", () => ({ visit: vi.fn() }));

const list = (state) => `
  <ul data-controller="job-status" data-job-status-url-value="/status">
    <li data-job-status-id="a" data-job-status-state="${state}"></li>
  </ul>`;

describe("job-status", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.stubGlobal("fetch", vi.fn(async () => answer({ a: "published" })));
  });

  it("visits the page when a job ends and the list is in no frame", async () => {
    await mount("job-status", JobStatusController, list("processing"));
    await vi.advanceTimersByTimeAsync(5000);

    expect(visit).toHaveBeenCalledWith(window.location.href, { action: "replace" });
  });

  // ⚠️ The tiles that the owner did not submit are outside the frame.
  it("loads only its frame when it is in one", async () => {
    await mount("job-status", JobStatusController, `<turbo-frame>${list("processing")}</turbo-frame>`);
    await vi.advanceTimersByTimeAsync(5000);

    expect(document.querySelector("turbo-frame").src).toBe(window.location.href);
    expect(visit).not.toHaveBeenCalled();
  });

  it("reloads a frame that already has a src", async () => {
    await mount("job-status", JobStatusController, `<turbo-frame>${list("processing")}</turbo-frame>`);
    const frame = document.querySelector("turbo-frame");
    frame.src = window.location.href;
    frame.reload = vi.fn();
    await vi.advanceTimersByTimeAsync(5000);

    expect(frame.reload).toHaveBeenCalledOnce();
  });

  it("asks again while the job runs", async () => {
    fetch.mockResolvedValue(answer({ a: "processing" }));
    await mount("job-status", JobStatusController, list("processing"));
    await vi.advanceTimersByTimeAsync(10000);

    expect(fetch).toHaveBeenCalledTimes(2);
    expect(visit).not.toHaveBeenCalled();
  });

  it("asks nothing when no job runs", async () => {
    await mount("job-status", JobStatusController, list("published"));
    await vi.advanceTimersByTimeAsync(5000);

    expect(fetch).not.toHaveBeenCalled();
  });
});
