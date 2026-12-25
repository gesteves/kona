import { defineConfig } from "vitest/config";

// The tests of the admin JavaScript. jsdom gives the DOM, and spec/javascript/setup.js cleans it
// after each test. jsdom upgrades no Web Awesome component, thus a test sets `value` and `loading`
// as plain properties.
export default defineConfig({
  test: {
    environment: "jsdom",
    include: [ "spec/javascript/**/*.test.js" ],
    setupFiles: [ "./spec/javascript/setup.js" ],
    clearMocks: true
  }
});
