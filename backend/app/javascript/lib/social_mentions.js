// The mention patterns of the composer on the Social page, and the substitution that the character
// count needs.
//
// ⚠️ MENTION CONTRACT. The three strings below are the sources of
// `SocialMentions::TOKEN_SOURCE`, `SocialMentions::DOMAIN_SOURCE`, and `Bluesky::URL_PATTERN`,
// character for character. `spec/contracts/social_mentions_contract_spec.rb` compares them.
//
// The browser needs its own copy because the count follows each keystroke, and it measures the
// text that Bluesky gets. A mention grows into a handle, thus a count of the raw words would
// permit a draft that Bluesky refuses.
//
// ⚠️ A difference between the two copies fails safe in both directions. The action ignores the
// row of a token that only the browser finds. A token that only Ruby finds has no row, thus the
// action removes its "@" and keeps the word. Neither one can tag the wrong account.
//
// ⚠️ No `u` flag on any of these. These patterns index by UTF-16 code unit, as the ranges that
// read them do, and `u` would change that.

export const TOKEN_SOURCE = "(?:^|[$|\\W])(@[a-zA-Z0-9](?:[a-zA-Z0-9._-]*[a-zA-Z0-9])?(?:@[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?)?)";
export const DOMAIN_SOURCE = "(?:[a-zA-Z0-9](?:[a-zA-Z0-9\\-]{0,61}[a-zA-Z0-9])?\\.)+[a-zA-Z](?:[a-zA-Z0-9\\-]{0,61}[a-zA-Z0-9])?";
export const URL_SOURCE = "(?:^|[$|\\W])(https?://\\S+)";

// A Bluesky handle is a domain. ⚠️ It is the one shape that this file knows, because the count
// measures the Bluesky text only. The server owns the other two networks.
const BLUESKY_HANDLE = new RegExp(`^${DOMAIN_SOURCE}$`);

/**
 * @param {string} value A handle, with no leading "@".
 * @returns {boolean} True when it has the shape of a Bluesky handle, which is a domain.
 */
export function isBlueskyHandle(value) {
  return BLUESKY_HANDLE.test(value ?? "");
}

// The characters that an address can end with, and the characters that close something that holds
// it. `URL_SOURCE` takes each character up to a space, thus `trimUrl` decides where an address
// ends.
// ⚠️ They are the copy of `Bluesky::URL_TERMINAL` and `Bluesky::URL_WRAPPERS`, and `trimUrl` is
// the copy of `Bluesky.trim_url`. spec/contracts/social_mentions_contract_spec.rb runs the two
// over the same addresses. `\p{Alphabetic}\p{Nd}` is what Ruby names `\p{Alnum}`.
const URL_TERMINAL = /[\p{Alphabetic}\p{Nd}\-_~\/#@$&*+=%]/u;
const URL_WRAPPERS = { ")": "(", "]": "[", ">": "<", "}": "{" };

/**
 * Removes the punctuation of the sentence from the end of an address.
 *
 * ⚠️ A closing bracket belongs to the address only when the address opened it, thus
 * `…/Kona_(Hawaii)` keeps its bracket and `(see …/a)` gives up the one that closes the aside.
 * ⚠️ It reads code points, as Ruby does, and not UTF-16 code units: an emoji is one character.
 * @param {string} url The address, as the pattern matched it.
 * @returns {string} The address alone.
 */
export function trimUrl(url) {
  const chars = [ ...String(url ?? "") ];
  const count = (wanted) => chars.filter((char) => char === wanted).length;
  const endsHere = () => {
    const last = chars.at(-1);
    if (URL_TERMINAL.test(last)) return true;

    const opener = URL_WRAPPERS[last];
    return !!opener && count(opener) >= count(last);
  };

  while (chars.length > 0 && !endsHere()) chars.pop();

  return chars.join("");
}

/**
 * The character ranges of each address, with the punctuation of the sentence outside them.
 *
 * ⚠️ `SocialText.url_ranges` trims the same way. Thus the mask of the typography, the mentions
 * that it skips, and the facets of a post all agree about where an address ends.
 * @returns {Array<[number, number]>}
 */
export function urlRanges(text) {
  const ranges = [];

  for (const [start, end] of groupRanges(text ?? "", URL_SOURCE)) {
    const url = trimUrl(String(text ?? "").slice(start, end));
    if (url === "") continue;

    ranges.push([start, start + url.length]);
  }
  return ranges;
}

/**
 * The character ranges of the first group of each match.
 * @param {string} source A pattern whose first group ends the match.
 * @returns {Array<[number, number]>}
 */
export function groupRanges(text, source) {
  const pattern = new RegExp(source, "g");
  const ranges = [];
  let match;

  while ((match = pattern.exec(text)) !== null) {
    const start = match.index + match[0].length - match[1].length;
    ranges.push([start, start + match[1].length]);
    // A match of no length would never move the cursor.
    if (match.index === pattern.lastIndex) pattern.lastIndex += 1;
  }
  return ranges;
}

/**
 * Each mention token of a text, in order, with its "@" and the spelling of the owner.
 *
 * ⚠️ A token inside a URL is not a token: to replace one would break the address.
 */
export function tokensOf(text) {
  const body = text ?? "";
  const skip = urlRanges(body);

  return groupRanges(body, TOKEN_SOURCE)
    .filter(([start]) => !skip.some(([from, to]) => start >= from && start < to))
    .map(([start, end]) => body.slice(start, end));
}

/** The key of a token in the mention map. ⚠️ It folds the case, as SocialMentions.key does. */
export function mentionKey(token) {
  return (token ?? "").replace(/^@/, "").toLowerCase();
}

// ⚠️ It names each character, as markdown_links.js does. `trim()` reads Unicode space and
// `String#strip` reads ASCII space, thus a value with a no-break space at its end would be a
// handle in one file and words in the other.
const TRIM = /^[ \t\r\n\f\v]+|[ \t\r\n\f\v]+$/g;

/**
 * The words that go in place of one token, for Bluesky.
 * @param {string|undefined} value The Bluesky field of that mention.
 */
function replacement(token, value) {
  const raw = (value ?? "").replace(TRIM, "");
  if (!raw) return token.replace(/^@/, "");

  const handle = raw.replace(/^@+/, "");
  if (BLUESKY_HANDLE.test(handle)) return `@${handle}`;

  // ⚠️ Plain words carry no "@" at all. It is the rule of SocialMentions.replacement.
  return raw.replaceAll("@", "");
}

/**
 * The text of a post as Bluesky will get it. The count measures this and not the raw words.
 *
 * ⚠️ It is one left-to-right pass, and never a replace for each entry of the map: a later token
 * would match a handle that an earlier replace wrote.
 * @param {Object<string, string>} values The Bluesky field of each mention, by key.
 */
export function blueskyText(text, values) {
  const body = text ?? "";
  const skip = urlRanges(body);
  let out = "";
  let last = 0;

  for (const [start, end] of groupRanges(body, TOKEN_SOURCE)) {
    if (skip.some(([from, to]) => start >= from && start < to)) continue;

    const token = body.slice(start, end);
    out += body.slice(last, start) + replacement(token, values?.[mentionKey(token)]);
    last = end;
  }
  return out + body.slice(last);
}
