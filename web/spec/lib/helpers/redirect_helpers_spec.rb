require 'spec_helper'

# spec_helper.rb includes each helper module, thus an example calls the instance methods of
# RedirectHelpers directly.
RSpec.describe RedirectHelpers do
  include_context 'default helper stubs'

  describe '#taxonomy_synonym_redirects' do
    def data
      OpenStruct.new(
        tags: [
          OpenStruct.new(tag: OpenStruct.new(path: '/tagged/triathlon/ironman-703/', synonyms: [ 'Half Ironman', '70.3' ])),
          OpenStruct.new(tag: OpenStruct.new(path: '/tagged/running/', synonyms: [])),
          OpenStruct.new(tag: OpenStruct.new(path: '/tagged/triathlon/', synonyms: [ 'Multisport' ]))
        ],
        redirects: [ OpenStruct.new(from: '/tagged/multisport') ] # a configured redirect already claims this
      )
    end

    it 'maps synonym slugs to the canonical concept page, with and without a slash at the end' do
      expect(taxonomy_synonym_redirects).to include(
        { from: '/tagged/half-ironman', to: '/tagged/triathlon/ironman-703/', status: 301 },
        { from: '/tagged/half-ironman/', to: '/tagged/triathlon/ironman-703/', status: 301 },
        { from: '/tagged/70-3', to: '/tagged/triathlon/ironman-703/', status: 301 },
        { from: '/tagged/70-3/', to: '/tagged/triathlon/ironman-703/', status: 301 }
      )
    end

    it 'skips synonyms that collide with a configured redirect' do
      froms = taxonomy_synonym_redirects.map { |r| r[:from] }
      expect(froms).not_to include('/tagged/multisport')
      expect(froms).not_to include('/tagged/multisport/')
    end
  end

  # ⚠️ The division into static rules and dynamic rules is a rule that a change can break, and it
  # is not a style choice: the Cloudflare parser counts each rule after the first dynamic rule as
  # dynamic. `partitioned_redirects` gives the limits.
  describe '#partitioned_redirects' do
    def taxonomy_synonym_redirects
      [ { from: '/tagged/half-ironman', to: '/tagged/triathlon/ironman-703/', status: 301 } ]
    end

    def data
      OpenStruct.new(redirects: @redirects || [])
    end

    # The pages of the build.
    def sitemap
      OpenStruct.new(resources: Array(@pages).map { |url| OpenStruct.new(url: url) })
    end

    def redirect(from, to, status = 301)
      OpenStruct.new(from: from, to: to, status: status)
    end

    it 'emits every exact-match rule before any splat or placeholder rule' do
      @redirects = [
        redirect('/old-splat/*', '/new/:splat'),
        redirect('/exact-one', '/new-one'),
        redirect('/with/:placeholder', '/other/:placeholder'),
        redirect('/exact-two', '/new-two')
      ]

      static_rules, dynamic_rules = partitioned_redirects

      expect(static_rules.map { |r| r[:from] }).to eq([
        '/tagged/half-ironman', '/exact-one', '/exact-two', '/tagged/half-ironman/', '/exact-one/', '/exact-two/'
      ])
      expect(dynamic_rules.map { |r| r[:from] })
        .to eq([ '/.well-known/host-meta*', '/.well-known/webfinger*', '/old-splat/*', '/with/:placeholder' ])
    end

    # A person writes each redirect in Contentful, and the deploy must not break for it.
    it 'drops a redirect from a path to itself, and keeps the first of two rules with one source' do
      @redirects = [
        redirect('/blog', '/blog/'),
        redirect('/old', '/new-one'),
        redirect('/old', '/new-two')
      ]

      static_rules, _ = partitioned_redirects
      rules = static_rules.select { |r| %w[/blog /old].include?(r[:from]) }
      expect(rules).to eq([ { from: '/old', to: '/new-one', status: 301 } ])
    end

    # A `_redirects` rule matches the path exactly, thus the other form of a link gives a 404.
    it 'writes an exact source with a slash at its end and without one' do
      @redirects = [ redirect('/old', '/new'), redirect('/older/', '/new') ]

      expect(partitioned_redirects.first).to include(
        { from: '/old/', to: '/new', status: 301 }, { from: '/older', to: '/new', status: 301 }
      )
    end

    it 'keeps the rule of the author when both forms have one' do
      @redirects = [ redirect('/old', '/one'), redirect('/old/', '/two') ]

      rules = partitioned_redirects.first.select { |r| r[:from].start_with?('/old') }
      expect(rules.map { |r| r.values_at(:from, :to) }).to eq([ %w[/old /one], %w[/old/ /two] ])
    end

    it 'adds no form for a file, a splat, or the path of a page' do
      @pages = [ '/about/' ]
      @redirects = [ redirect('/rss.xml', '/feed.xml'), redirect('/s/*', '/n/:splat'), redirect('/about', '/me/') ]

      froms = partitioned_redirects.flatten.map { |r| r[:from] }
      expect(froms).not_to include('/rss.xml/', '/s/*/', '/about/')
    end

    it 'counts the taxonomy synonym redirects as static' do
      static_rules, _ = partitioned_redirects

      expect(static_rules.map { |r| r[:from] }).to include('/tagged/half-ironman')
    end

    # Both stop a deploy (code 100324), and a Contentful entry can cause them.
    it 'drops an absolute-URL source' do
      @redirects = [ redirect('https://old.example.com/post', '/post') ]

      expect(partitioned_redirects.flatten.map { |r| r[:from] }).not_to include('https://old.example.com/post')
    end

    it 'drops a 200 proxy rewrite pointing at an absolute URL' do
      @redirects = [
        redirect('/proxied', 'https://upstream.example.com/thing', 200),
        redirect('/proxied-relative', '/thing', 200)
      ]

      froms = partitioned_redirects.flatten.map { |r| r[:from] }
      expect(froms).not_to include('/proxied')
      expect(froms).to include('/proxied-relative')
    end
  end

  describe '#dynamic_redirect_source?' do
    it 'is true for a splat or a :placeholder, false for an exact path' do
      expect(dynamic_redirect_source?('/a/*')).to be(true)
      expect(dynamic_redirect_source?('/a/:name')).to be(true)
      expect(dynamic_redirect_source?('/a/b')).to be(false)
      expect(dynamic_redirect_source?('/a/b.html')).to be(false)
    end

    # This matches too much, on purpose: a colon with a letter after it counts at each position,
    # thus a source that only looks like a placeholder becomes a dynamic rule. A static rule that
    # this code calls dynamic causes no damage. A dynamic rule that this code calls static stops the
    # deploy.
    it 'treats a mid-segment colon as a placeholder' do
      expect(dynamic_redirect_source?('/a:b')).to be(true)
    end
  end
end
