# Makes the index of the published posts, which the build writes as `/entries.json`. The
# `find_entries` tool of the MCP server (src/mcp.ts) reads it. src/entry-search.ts gives its type.
module EntryIndexHelpers
  # Lists each published post, with the newest first. The tags of a post include the parents of each
  # tag, thus a search for a parent finds the posts of its children.
  # ⚠️ Do not add the drafts. The URL of a draft preview is a secret, and this file is public.
  # @return [Array<Hash>] The items: `title`, `path`, `published`, `summary`, `tags`, `sections`.
  def entries_index
    published_articles.map do |entry|
      {
        title: sanitize(entry.title),
        path: url_for(entry.path),
        published: published_datetime(entry).iso8601,
        summary: sanitize(entry.summary)&.squish,
        tags: Array(entry.contentful_metadata&.tags).flat_map { |tag| concept_chain(tag.id) }.uniq,
        sections: entry_sections(entry)
      }.compact
    end
  end

  # Splits the plain text of a post at each `h2`.
  # @param entry [Object] An Article or a Short.
  # @return [Array<Hash>] The `{ heading:, text: }` items. The text before the first `h2` has no
  #   `heading`. A section with no text is absent.
  def entry_sections(entry)
    sections = [ { heading: nil, text: +"" } ]
    entry_fragment(entry).children.each do |node|
      if node.name == "h2"
        sections << { heading: node.text.squish, text: +"" }
      else
        text = node.xpath("descendant-or-self::text()[not(ancestor::script or ancestor::style)]").map(&:text).join
        sections.last[:text] << text << " "
      end
    end
    sections.each { |section| section[:text] = section[:text].squish }
            .reject { |section| section[:text].blank? }
            .map(&:compact)
  end
end
