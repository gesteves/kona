import { Application } from "@hotwired/stimulus";

const applications = [];

/**
 * Puts one controller on markup and starts Stimulus.
 * @param {string} identifier The Stimulus identifier.
 * @param {Function} controllerClass The class of the controller.
 * @param {string} html The markup of the body, with an element for the controller.
 * @returns {Promise<{element: HTMLElement, controller: object}>} The element and its controller.
 */
export async function mount(identifier, controllerClass, html) {
  document.body.innerHTML = html;

  const application = new Application(document.documentElement);
  // Stimulus only logs an error of a controller. Make it fail the test.
  application.handleError = (error) => {
    throw error;
  };
  application.register(identifier, controllerClass);
  await application.start();
  applications.push(application);

  const element = document.querySelector(`[data-controller~="${identifier}"]`);
  return { element, controller: application.getControllerForElementAndIdentifier(element, identifier) };
}

/** Stops each application, thus each controller disconnects. */
export function unmountAll() {
  while (applications.length) applications.pop().stop();
}

/**
 * Makes a promise that the test settles.
 * @returns {{promise: Promise, resolve: Function, reject: Function}} The promise and its controls.
 */
export function deferred() {
  let resolve, reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

/**
 * Makes the answer of a `fetch`.
 * @param {object} body The JSON body.
 * @param {object} [options]
 * @param {boolean} [options.ok] False for a refusal.
 * @returns {object} The parts of a Response that the admin reads.
 */
export function answer(body, { ok = true } = {}) {
  return { ok, json: async () => body };
}

/** Waits for the promises that are ready. */
export async function settle() {
  for (let i = 0; i < 10; i++) await Promise.resolve();
}
