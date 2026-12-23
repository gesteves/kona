import { describe, it, expect } from 'vitest';
import { findEntries, formatResults, tagIds } from '../src/entry-search';
import type { EntryFilters, IndexedEntry } from '../src/entry-search';

const tag = (id: string, name: string) => ({
  id,
  name,
  path: `/tagged/${id}/`,
});

const entry = (
  path: string,
  published: string,
  attrs: Partial<IndexedEntry> = {}
): IndexedEntry => ({
  title: 'Untitled',
  path,
  published: `${published}T20:00:00-07:00`,
  tags: [],
  sections: [],
  ...attrs,
});

const reports = tag('race-reports', 'Race Reports');
const triathlon = tag('triathlon', 'Triathlon');

const entries = [
  entry('/cda/', '2026-06-26', {
    title: 'Race Report: Coeur d’Alene',
    summary: 'A hot day.',
    tags: [reports, triathlon, tag('cda', 'Ironman 70.3 Coeur d’Alene')],
    sections: [
      { text: 'We drove to Idaho.' },
      { heading: 'The Swim', text: 'The water was calm.' },
      { heading: 'The Run', text: 'My legs were cramping on the hills.' },
    ],
  }),
  entry('/gear/', '2025-12-31', {
    title: 'New Shoes',
    tags: [tag('gear', 'Gear')],
    sections: [{ text: 'A brunch run. No cramps.' }],
  }),
  entry('/boise/', '2025-07-30', {
    title: 'Race Report: Boise',
    tags: [reports, triathlon],
    sections: [{ text: 'Wind on the bike.' }],
  }),
];

const paths = (filters: EntryFilters) => {
  const results = findEntries(entries, filters);
  return results === 'unknown-tag' ? results : results.map((r) => r.entry.path);
};

describe('findEntries', () => {
  it('gives each post, in the order of the index, with no filter', () => {
    expect(paths({})).toEqual(['/cda/', '/gear/', '/boise/']);
    expect(paths({ query: ' ', tag: ' ' })).toHaveLength(3);
  });

  it.each(['race-reports', 'Race Reports', '/tagged/race-reports/'])(
    'finds the tag %s',
    (value) => {
      expect(paths({ tag: value })).toEqual(['/cda/', '/boise/']);
    }
  );

  it('tells an unknown tag from a tag with no result', () => {
    expect(paths({ tag: 'curling' })).toBe('unknown-tag');
    expect(paths({ tag: 'gear', from: '2026-01-01' })).toEqual([]);
  });

  it('includes the first and the last date, in the time zone of the site', () => {
    expect(paths({ from: '2025-07-30', to: '2025-12-31' })).toEqual([
      '/gear/',
      '/boise/',
    ]);
  });

  it.each(['coeur dalene', "Coeur d'Alene", 'COEUR'])(
    'ignores case and apostrophes: %s',
    (query) => {
      expect(paths({ query })).toEqual(['/cda/']);
    }
  );

  it('ignores accents', () => {
    expect(paths({ query: 'Boisé' })).toEqual(['/boise/']);
  });

  it('matches the start of a word only', () => {
    expect(paths({ query: 'cramp' })).toEqual(['/cda/', '/gear/']);
    expect(paths({ query: 'unch' })).toEqual([]);
  });

  it('needs each word, in any field', () => {
    expect(paths({ query: 'report wind' })).toEqual(['/boise/']);
    expect(paths({ query: 'report wind idaho' })).toEqual([]);
  });

  it('puts a match in the title before a match in the text', () => {
    const list = [
      entry('/text/', '2026-02-01', { sections: [{ text: 'swim swim swim' }] }),
      entry('/title/', '2026-01-01', { title: 'Swim' }),
    ];
    const results = findEntries(list, { query: 'swim' });
    expect(results).toMatchObject([
      { entry: { path: '/title/' } },
      { entry: { path: '/text/' } },
    ]);
  });

  it('combines the filters', () => {
    expect(paths({ query: 'cramp', tag: 'race-reports' })).toEqual(['/cda/']);
  });

  it('finds nothing for a query with no letter and no digit', () => {
    expect(paths({ query: '???' })).toEqual([]);
  });

  it('gives the excerpt of the section with the match', () => {
    expect(findEntries(entries, { query: 'cramp idaho legs' })).toMatchObject([
      { excerpt: 'The Run: My legs were cramping on the hills.' },
    ]);
  });

  it('cuts a long excerpt on each side', () => {
    const filler = Array(40).fill('x').join(' ');
    const list = [
      entry('/a/', '2026-01-01', {
        sections: [{ text: `${filler} swim ${filler}` }],
      }),
    ];
    const side = Array(15).fill('x').join(' ');
    expect(findEntries(list, { query: 'swim' })).toMatchObject([
      { excerpt: `…${side} swim ${side}…` },
    ]);
  });

  it('gives no excerpt when only the title matches', () => {
    const [result] = findEntries(entries, { query: 'boise' }) as object[];
    expect(result).toMatchObject({ excerpt: undefined });
  });
});

describe('tagIds', () => {
  it('gives each tag one time', () => {
    expect(tagIds(entries)).toEqual([
      'cda',
      'gear',
      'race-reports',
      'triathlon',
    ]);
  });
});

describe('formatResults', () => {
  const all = entries.map((e) => ({ entry: e }));

  it('writes one line for each post, and tells where the next part starts', () => {
    expect(formatResults(all, 2, 0)).toBe(
      '3 posts (more at offset 2)\n' +
        '- 2026-06-26 [Race Report: Coeur d’Alene](/cda/): A hot day.\n' +
        '- 2025-12-31 [New Shoes](/gear/)'
    );
    expect(formatResults(all, 2, 2)).toBe(
      '3 posts\n- 2025-07-30 [Race Report: Boise](/boise/)'
    );
  });

  it('writes the excerpt below its post', () => {
    expect(
      formatResults([{ entry: entries[1], excerpt: 'A cut' }], 10, 0)
    ).toBe('1 post\n- 2025-12-31 [New Shoes](/gear/)\n  A cut');
  });

  it('gives the total only when there is no result', () => {
    expect(formatResults([], 10, 0)).toBe('0 posts');
  });
});
