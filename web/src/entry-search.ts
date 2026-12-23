// The search of the find_entries tool: the filters, the score, and the text of the answer. It scans
// each post at each call, because the blog is small.

/** One post of `/entries.json`. lib/helpers/entry_index_helpers.rb makes it. */
export type IndexedEntry = {
  title: string;
  path: string;
  /** An ISO 8601 time, with the offset of the time zone of the site. */
  published: string;
  summary?: string;
  tags: { id: string; name: string; path: string }[];
  sections: { heading?: string; text: string }[];
};

export type EntryFilters = {
  query?: string;
  tag?: string;
  /** The first and the last publish date, as YYYY-MM-DD. */
  from?: string;
  to?: string;
};

export type EntryResult = { entry: IndexedEntry; excerpt?: string };

/** The number of words on each side of the match in an excerpt. */
const EXCERPT_RADIUS = 15;

/** The score of one word in each field. The text gives one point for each match, up to its limit. */
const SCORES = { title: 50, tags: 20, summary: 10, textLimit: 9 };

/**
 * Makes text easy to compare: no case, no accents, no apostrophes, and one space between words.
 * @returns The text with a space at its start, thus `" swim"` matches the start of a word only.
 */
function fold(text: string): string {
  const plain = text
    .normalize('NFD')
    .replace(/[\u0300-\u036f'’]/g, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
  return ` ${plain}`;
}

/**
 * Gives the search terms of a query.
 * @returns Each different word, with a space at its start. A blank query gives an empty list.
 */
const termsOf = (query: string): string[] => [
  ...new Set(
    fold(query)
      .split(' ')
      .filter(Boolean)
      .map((word) => ` ${word}`)
  ),
];

/** Counts the matches of a term in folded text. */
const count = (text: string, term: string): number =>
  text.split(term).length - 1;

/**
 * Cuts the words around the first match from the section that has the most of the terms.
 * @param entry The post.
 * @param folded The folded text of each section, in the same order.
 * @param terms The search terms.
 * @returns The excerpt, after the heading of its section, or undefined if the text has no match.
 */
function excerptOf(
  entry: IndexedEntry,
  folded: string[],
  terms: string[]
): string | undefined {
  const matches = folded.map(
    (text) => terms.filter((term) => text.includes(term)).length
  );
  const most = Math.max(0, ...matches);
  if (most === 0) return undefined;

  const { heading, text } = entry.sections[matches.indexOf(most)];
  const words = text.split(' ');
  const hit = words.findIndex((word) => {
    const plain = fold(word);
    return terms.some((term) => plain.includes(term));
  });
  const start = Math.max(0, hit - EXCERPT_RADIUS);
  const end = hit + EXCERPT_RADIUS + 1;
  const cut = words.slice(start, end).join(' ');
  return `${heading ? `${heading}: ` : ''}${start > 0 ? '…' : ''}${cut}${end < words.length ? '…' : ''}`;
}

/**
 * Compares one post with the search terms.
 * @returns The score and the excerpt, or undefined if a term is not in the post.
 */
function match(
  entry: IndexedEntry,
  terms: string[]
): (EntryResult & { score: number }) | undefined {
  const title = fold(entry.title);
  const tags = entry.tags.map((tag) => fold(tag.name)).join('');
  const summary = fold(entry.summary ?? '');
  const sections = entry.sections.map(({ heading, text }) =>
    fold(`${heading ?? ''} ${text}`)
  );
  const body = sections.join('');

  let score = 0;
  for (const term of terms) {
    const points =
      (title.includes(term) ? SCORES.title : 0) +
      (tags.includes(term) ? SCORES.tags : 0) +
      (summary.includes(term) ? SCORES.summary : 0) +
      Math.min(count(body, term), SCORES.textLimit);
    if (points === 0) return undefined;
    score += points;
  }
  return { entry, score, excerpt: excerptOf(entry, sections, terms) };
}

/**
 * Lists the id of each tag that a post has.
 * @returns The ids, in alphabetical order.
 */
export const tagIds = (entries: IndexedEntry[]): string[] =>
  [...new Set(entries.flatMap((e) => e.tags.map((tag) => tag.id)))].sort();

/**
 * Finds the posts that agree with each filter.
 *
 * Each post has the parents of its tags also, thus a parent tag finds the posts of its children.
 * @param entries The index, with the newest post first.
 * @param filters The filters. A filter that is absent or blank permits each post.
 * @returns The posts with the best score first, and the newest first for an equal score. With no
 *   query, the newest first. `unknown-tag` if no post has the tag.
 */
export function findEntries(
  entries: IndexedEntry[],
  { query = '', tag = '', from, to }: EntryFilters
): EntryResult[] | 'unknown-tag' {
  let found = entries;

  if (tag.trim() !== '') {
    const wanted = fold(tag);
    found = found.filter((entry) =>
      entry.tags.some(({ id, name, path }) =>
        [id, name, path].some((value) => fold(value) === wanted)
      )
    );
    if (found.length === 0) return 'unknown-tag';
  }

  found = found.filter(({ published }) => {
    const date = published.slice(0, 10);
    return (!from || date >= from) && (!to || date <= to);
  });

  if (query.trim() === '') return found.map((entry) => ({ entry }));
  const terms = termsOf(query);
  if (terms.length === 0) return [];
  return found
    .map((entry) => match(entry, terms))
    .filter((result) => result !== undefined)
    .sort((a, b) => b.score - a.score);
}

/**
 * Writes one part of the results as compact text, because each character costs tokens.
 * @param results All the results.
 * @param limit The most results to write.
 * @param offset The number of results to skip.
 * @returns A line with the total, then the line of each post and its excerpt.
 */
export function formatResults(
  results: EntryResult[],
  limit: number,
  offset: number
): string {
  const next = offset + limit;
  const more = next < results.length ? ` (more at offset ${next})` : '';
  const total = `${results.length} ${results.length === 1 ? 'post' : 'posts'}${more}`;
  const lines = results.slice(offset, next).map(({ entry, excerpt }) => {
    const { published, title, path, summary } = entry;
    const line = `- ${published.slice(0, 10)} [${title}](${path})${summary ? `: ${summary}` : ''}`;
    return excerpt ? `${line}\n  ${excerpt}` : line;
  });
  return [total, ...lines].join('\n');
}
