import { afterEach, vi } from "vitest";
import { unmountAll } from "./helpers";

afterEach(() => {
  // ⚠️ The controllers disconnect first, thus their `disconnect` finds a live tree.
  unmountAll();
  document.body.innerHTML = "";
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  vi.useRealTimers();
});
