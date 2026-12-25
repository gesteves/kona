import { Controller } from '@hotwired/stimulus';

// ⚠️ The width at which the full navigation is always on screen. It must be the same as
// `$bp-medium` in base/_variables.scss.
const WIDE_SCREEN = '(min-width: 768px)';

/**
 * Opens and closes the navigation menu, and keeps the ARIA state of its button correct.
 *
 * The controller is on <body>, because an open menu changes the full page: the body takes the
 * `open` class and becomes fixed, and the content behind the menu becomes inert. Its targets are
 * the `nav` element, the `menu` list and its `button`, and each `background` element.
 *
 * ⚠️ The header is not a `background` target, on purpose: it contains the menu and its button,
 * thus an inert header would leave the user with no way out.
 */
export default class extends Controller {
  static classes = ['open'];
  static targets = ['nav', 'button', 'menu', 'background'];
  static values = {
    openAriaLabel: { type: String, default: 'Open menu' },
    closeAriaLabel: { type: String, default: 'Close menu' },
  };

  /**
   * Closes the menu when the screen becomes wide, for example when a reader turns a phone.
   *
   * ⚠️ The menu button is not on screen at that width, and an open menu keeps the page fixed. Thus
   * without this, the reader cannot scroll and cannot close the menu.
   */
  connect() {
    this.wideScreen = window.matchMedia(WIDE_SCREEN);
    this.closeOnWideScreen = ({ matches }) => {
      if (matches) this.closeNav();
    };
    this.wideScreen.addEventListener('change', this.closeOnWideScreen);
  }

  /** Opens the navigation menu, or closes it. */
  toggleNav(event) {
    event.preventDefault();
    this.isNavOpen() ? this.closeNav() : this.openNav();
  }

  openNav() {
    // The open menu makes <body> fixed, which makes the scroll height of the document zero. Keep
    // the position of the reader, thus a close puts them back and not at the top.
    this.scrollY = window.scrollY;
    this.element.classList.add(this.openClass);
    this.element.style.top = `-${this.scrollY}px`;
    this.setBackgroundInert(true);
    this.updateButtonAttributes();
    this.focusMenu();
  }

  /**
   * Moves the focus into the menu on an open, and back to the button on a close.
   *
   * ⚠️ This is necessary, and not an improvement: the list is before its own button in the DOM,
   * and each element after the button is inert while the menu is open. Thus without this code, Tab
   * from the button goes nowhere, and the only way into the menu is shift-Tab.
   */
  focusMenu() {
    if (!this.hasMenuTarget) return;
    this.menuTarget.querySelector('a, button')?.focus();
  }

  /**
   * Closes the navigation menu. turbo:before-cache and search:close also call it, thus it runs
   * when the menu is open and when it is closed. Only the scroll position has a condition.
   */
  closeNav() {
    const wasOpen = this.isNavOpen();
    this.element.classList.remove(this.openClass);
    this.setBackgroundInert(false);
    this.updateButtonAttributes();

    if (!wasOpen) return;
    this.releaseBody();

    // Do this only while the focus is in the nav. For the two other callers, a move of the focus to
    // the menu button would be incorrect.
    if (this.hasNavTarget && this.navTarget.contains(document.activeElement)) {
      this.focusButton();
    }
  }

  /** Gives the focus to the menu button. The search controller also calls it, as an outlet. */
  focusButton() {
    if (this.hasButtonTarget) this.buttonTarget.focus();
  }

  /** Removes each inert attribute and the fixed body when the element goes away. */
  disconnect() {
    this.wideScreen.removeEventListener('change', this.closeOnWideScreen);
    const wasOpen = this.isNavOpen();
    this.element.classList.remove(this.openClass);
    this.setBackgroundInert(false);
    if (wasOpen) this.releaseBody();
  }

  /** Puts the body back at the scroll position from before the menu opened. */
  releaseBody() {
    this.element.style.top = '';
    window.scrollTo(0, this.scrollY ?? 0);
  }

  /**
   * Removes the page behind the menu from the tab order and from the accessibility tree. The menu
   * covers the full viewport, thus without this the reader can use Tab to go through it into
   * content that they cannot see.
   */
  setBackgroundInert(inert) {
    this.backgroundTargets.forEach((element) => {
      element.inert = inert;
    });
  }

  /** Changes the ARIA attributes of the button to agree with the state of the nav. */
  updateButtonAttributes() {
    if (!this.hasButtonTarget) return;
    this.buttonTarget.setAttribute('aria-expanded', this.isNavOpen());
    this.buttonTarget.setAttribute(
      'aria-label',
      this.isNavOpen() ? this.closeAriaLabelValue : this.openAriaLabelValue
    );
  }

  /** @returns {boolean} True if the navigation menu is open. */
  isNavOpen() {
    return this.element.classList.contains(this.openClass);
  }
}
