import { Controller } from '@hotwired/stimulus';
import { absoluteUrl, sendNotification } from '../lib/utils';
import { trackEvent } from '../lib/analytics';

/** The time that the check stays in place of the link icon after a copy. */
const CONFIRMATION_MS = 2000;

export default class extends Controller {
  static classes = ['hidden'];
  static targets = ['link', 'check'];
  static values = {
    successMessage: {
      type: String,
      default: 'The link has been copied to your clipboard.',
    },
  };

  /**
   * Stops the revert timer and puts the link icon back. ⚠️ Turbo makes its snapshot before the
   * disconnect, thus without the revert a copy that is less than two seconds old comes back from
   * the cache with a check that stays for all time.
   */
  disconnect() {
    clearTimeout(this.revertTimer);
    if (this.hasLinkTarget && this.hasCheckTarget) {
      this.linkTarget.classList.remove(this.hiddenClass);
      this.checkTarget.classList.add(this.hiddenClass);
    }
  }

  /**
   * Copies the permalink to the clipboard with the native Clipboard API, and stops the navigation
   * of the link. It runs in the click, thus the browser permits writeText.
   */
  copy(event) {
    event.preventDefault();
    if (!navigator.clipboard) return this.unsuccessfulCopy();
    const permalink = this.getPermalink();
    navigator.clipboard
      .writeText(permalink)
      .then(() => this.successfulCopy(permalink))
      .catch(() => this.unsuccessfulCopy());
  }

  /** @returns {string} The href of the button, as an absolute permalink. */
  getPermalink() {
    return absoluteUrl(this.element.getAttribute('href'));
  }

  /**
   * Puts a check in place of the link icon for a short time, shows a toast, and records the copy.
   */
  successfulCopy(permalink) {
    if (this.hasLinkTarget && this.hasCheckTarget) {
      this.linkTarget.classList.add(this.hiddenClass);
      this.checkTarget.classList.remove(this.hiddenClass);
      // After a second copy, the timer of the first one must not remove the check too soon.
      clearTimeout(this.revertTimer);
      this.revertTimer = setTimeout(() => {
        this.linkTarget.classList.remove(this.hiddenClass);
        this.checkTarget.classList.add(this.hiddenClass);
      }, CONFIRMATION_MS);
    }

    sendNotification(this.successMessageValue);
    trackEvent('Copy to Clipboard', { url: permalink });
  }

  /** Tells the reader that the copy failed. */
  unsuccessfulCopy() {
    sendNotification('Failed to copy link to clipboard.', 'error');
  }
}
