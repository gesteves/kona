import { describe, expect, it, vi } from 'vitest';
import NavController from '../../../source/javascripts/stimulus/controllers/nav_controller';
import { flushDom, mount } from '../helpers';

// A class on <body> holds the open or closed state, because the menu covers the full screen on a
// mobile device. Thus the controller is on <body>, and its work is to keep that class and the ARIA
// state of the button the same.

const MARKUP = `
  <nav data-nav-target="nav">
    <button data-nav-target="button"
            data-action="nav#toggleNav"
            aria-expanded="false"
            aria-label="Open menu">Menu</button>
  </nav>
  <main data-nav-target="background"></main>
`;

/** Puts the controller on <body>, as layouts/layout.erb does. `mount` writes the body content only. */
const onBody =
  (attributes = {}) =>
  (document) => {
    const all = {
      'data-controller': 'nav',
      'data-nav-open-class': 'nav-open',
      'data-action': 'search:close@document->nav#closeNav',
      ...attributes,
    };
    Object.entries(all).forEach(([name, value]) =>
      document.body.setAttribute(name, value)
    );
  };

const mountNav = (markup = MARKUP, attributes = {}) =>
  mount('nav', NavController, markup, onBody(attributes));
const button = () => document.querySelector('[data-nav-target="button"]');
const isOpen = () => document.body.classList.contains('nav-open');

describe('nav controller', () => {
  it('opens on the first toggle and updates the button state', async () => {
    const { element } = await mountNav();

    element.querySelector('button').click();

    expect(isOpen()).toBe(true);
    expect(button().getAttribute('aria-expanded')).toBe('true');
    expect(button().getAttribute('aria-label')).toBe('Close menu');
  });

  it('closes again on a second toggle', async () => {
    const { element } = await mountNav();

    element.querySelector('button').click();
    element.querySelector('button').click();

    expect(isOpen()).toBe(false);
    expect(button().getAttribute('aria-expanded')).toBe('false');
    expect(button().getAttribute('aria-label')).toBe('Open menu');
  });

  it('suppresses the default action so the trigger link does not navigate', async () => {
    const { element } = await mountNav();
    const event = new MouseEvent('click', { bubbles: true, cancelable: true });

    element.querySelector('button').dispatchEvent(event);

    expect(event.defaultPrevented).toBe(true);
  });

  it('closes when search opens, so dismissing search returns to the page', async () => {
    // On a mobile screen, the Search item is in the open menu. search#open sends `search:close` on
    // the document, thus the menu does not stay behind the modal.
    const { element } = await mountNav();
    element.querySelector('button').click();

    document.dispatchEvent(new CustomEvent('search:close'));

    expect(isOpen()).toBe(false);
    expect(button().getAttribute('aria-expanded')).toBe('false');
  });

  it('is a no-op when closing an already-closed menu', async () => {
    await mountNav();

    document.dispatchEvent(new CustomEvent('search:close'));

    expect(isOpen()).toBe(false);
  });

  // The open menu covers the full viewport. Without inert, the reader can use Tab to go through it
  // into page content that they cannot see.
  it('makes the page behind the menu inert while it is open', async () => {
    const { element } = await mountNav();
    const main = document.querySelector('main');

    element.querySelector('button').click();
    expect(main.inert).toBe(true);

    element.querySelector('button').click();
    expect(main.inert).toBe(false);
  });

  // The open menu makes <body> fixed, and the scroll height then becomes zero. Thus the code must
  // keep the offset and put it back, or a close of the menu takes the reader to the top with no
  // message.
  it('restores the scroll position when the menu closes', async () => {
    const { element } = await mountNav();
    window.scrollY = 1200;
    const scrollTo = vi.fn();
    window.scrollTo = scrollTo;

    element.querySelector('button').click();
    expect(document.body.style.top).toBe('-1200px');

    element.querySelector('button').click();
    expect(document.body.style.top).toBe('');
    expect(scrollTo).toHaveBeenCalledWith(0, 1200);
  });

  // A disconnect that comes by another route than turbo:before-cache, for example a morph of
  // the header, must not leave the reader at the top of the page.
  it('restores the scroll position when the element goes away while the menu is open', async () => {
    const { element } = await mountNav();
    window.scrollY = 800;
    const scrollTo = vi.fn();
    window.scrollTo = scrollTo;

    element.querySelector('button').click();
    // <body> stays in the document, and the controller leaves it.
    element.removeAttribute('data-controller');
    await flushDom();

    expect(document.body.style.top).toBe('');
    expect(scrollTo).toHaveBeenCalledWith(0, 800);
  });

  // The menu button is not on screen at that width, and an open menu keeps <body> fixed.
  it('closes when the screen becomes wide, and stops the check when it goes away', async () => {
    const query = new EventTarget();
    window.matchMedia = vi.fn(() => query);
    const change = (matches) =>
      query.dispatchEvent(Object.assign(new Event('change'), { matches }));
    const { element } = await mountNav();
    expect(window.matchMedia).toHaveBeenCalledWith('(min-width: 768px)');

    element.querySelector('button').click();
    change(false);
    expect(isOpen()).toBe(true);
    change(true);
    expect(isOpen()).toBe(false);
    expect(document.body.style.top).toBe('');

    element.removeAttribute('data-controller');
    await flushDom();
    document.body.classList.add('nav-open');
    change(true);
    expect(isOpen()).toBe(true);
  });

  it('does not scroll when closing a menu that was never open', async () => {
    await mountNav();
    const scrollTo = vi.fn();
    window.scrollTo = scrollTo;

    document.dispatchEvent(new CustomEvent('search:close'));

    expect(scrollTo).not.toHaveBeenCalled();
  });

  it('uses custom ARIA labels when supplied', async () => {
    const { element } = await mountNav(
      `<nav data-nav-target="nav">
         <button data-nav-target="button" data-action="nav#toggleNav"></button>
       </nav>`,
      {
        'data-nav-open-aria-label-value': 'Abrir menú',
        'data-nav-close-aria-label-value': 'Cerrar menú',
      }
    );

    element.querySelector('button').click();
    expect(button().getAttribute('aria-label')).toBe('Cerrar menú');

    element.querySelector('button').click();
    expect(button().getAttribute('aria-label')).toBe('Abrir menú');
  });
});
