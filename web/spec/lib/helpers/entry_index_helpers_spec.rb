require 'spec_helper'

RSpec.describe EntryIndexHelpers do
  include_context 'a taxonomy'
  include_context 'default helper stubs'

  # `data` of the taxonomy doubles has no pages, and entry_fragment needs an id only to keep its
  # result. Thus the doubles have no `sys`.
  def post(**attrs)
    article(slug: 'a-race', **attrs).tap { |a| a.path = '/2024/01/01/a-race/index.html' }
  end

  describe '#entries_index' do
    it 'gives the fields of a post' do
      entry = post(title: 'A Race', summary: "Two\nlines", intro: 'Intro.')
      entry.contentful_metadata = OpenStruct.new(tags: [ OpenStruct.new(id: 'news', name: 'News', path: '/tagged/news/') ])
      stub_corpus([ entry ])

      expect(entries_index).to eq([ {
        title: 'A Race',
        path: '/2024/01/01/a-race/',
        published: '2024-01-01T10:00:00+00:00',
        summary: 'Two lines',
        tags: [ { id: 'news', name: 'News', path: '/tagged/news/' } ],
        sections: [ { text: 'Intro.' } ]
      } ])
    end

    # find_entries compares a tag with this list, and a post often has the child tag only.
    it 'gives the parents of each tag, each one time' do
      entry = post
      entry.contentful_metadata = OpenStruct.new(tags: [
        concept('zwift', 'Zwift', path: '/tagged/tech/apps/zwift/'),
        concept('trainerroad', 'TrainerRoad', path: '/tagged/tech/apps/trainerroad/')
      ])
      stub_corpus([ entry ])

      expect(entries_index.first[:tags].map { |t| t[:id] }).to eq(%w[tech apps zwift trainerroad])
    end

    it 'never gives a draft, because the file is public' do
      stub_corpus([ post(title: 'Secret', draft: true), post(title: 'Public') ])

      expect(entries_index.map { |e| e[:title] }).to eq([ 'Public' ])
    end

    it 'has no summary when the post has none' do
      stub_corpus([ post ])

      expect(entries_index.first).not_to have_key(:summary)
    end
  end

  describe '#entry_sections' do
    it 'splits the text at each h2, and keeps an h3 in its section' do
      body = "Start.\n\n## The Swim\n\nCold *water*.\n\n### Exit\n\nStairs.\n\n## The Bike\n\nHills."

      expect(entry_sections(post(intro: 'Intro.', body: body))).to eq([
        { text: 'Intro. Start.' },
        { heading: 'The Swim', text: 'Cold water. Exit Stairs.' },
        { heading: 'The Bike', text: 'Hills.' }
      ])
    end

    it 'does not keep the code of a script' do
      expect(entry_sections(post(body: "Text.\n\n<div><script>var x = 1;</script></div>"))).to eq([ { text: 'Text.' } ])
    end
  end
end
