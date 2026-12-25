import { beforeEach, describe, expect, it, vi } from "vitest";
import SocialController from "../../../app/javascript/controllers/social_controller";
import { toast } from "../../../app/javascript/lib/toast";

vi.mock("../../../app/javascript/lib/toast", () => ({ toast: vi.fn() }));

// The handler reads the button and the words only, thus this needs no full composer.
describe("social#submitted", () => {
  let page;
  const end = (detail) => SocialController.prototype.submitted.call(page, { detail });

  beforeEach(() => {
    page = { submitTarget: { loading: true }, words: { submit_unreachable: "Check the networks." } };
  });

  it("frees the button and says to check the networks when no answer came", () => {
    end({ success: false, error: new TypeError("Failed to fetch") });

    expect(page.submitTarget.loading).toBe(false);
    expect(toast).toHaveBeenCalledWith("Check the networks.", "danger");
  });

  it("frees the button with no message when the server refused the draft", () => {
    end({ success: false, fetchResponse: {} });

    expect(page.submitTarget.loading).toBe(false);
    expect(toast).not.toHaveBeenCalled();
  });

  it("keeps the button busy after a success, because the page changes", () => {
    end({ success: true, fetchResponse: {} });

    expect(page.submitTarget.loading).toBe(true);
  });
});
