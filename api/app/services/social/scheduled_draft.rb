# The draft of a scheduled post, as the owner typed it, for "Edit post" on the Home page. The jobs of
# the post hold only the final text of each network.
#
# ⚠️ It holds the mention map of that one post. Do not read it for another post: an old handle can tag
# a stranger. Refer to .claude/rules/admin-social.md.
class ScheduledDraft
  KEY_PREFIX = "social:scheduled-draft:".freeze

  # @!attribute posts [Array<Hash>] As `SocialDraft#posts`.
  # @!attribute mentions [Array<Hash>] As `SocialDraft#mention_rows`.
  # @!attribute networks [Array<String>] The key of each network of the post.
  # @!attribute topic [String]
  # @!attribute settings [Hash, nil] As `SocialSettings#to_h`.
  Saved = Data.define(:posts, :mentions, :networks, :topic, :settings) do
    # ⚠️ A draft from before the post settings has none, and it must still open.
    def initialize(settings: nil, **rest) = super
  end

  # Keeps a draft until its post goes out.
  # @param id [String] The id of its ScheduledPost.
  # @param draft [SocialDraft]
  # @param networks [Array<String>] The networks that got a job.
  # @param at [Time] The time of the post.
  def self.save(id, draft, networks:, at:)
    saved = Saved.new(posts: draft.posts, mentions: draft.mention_rows, networks: networks, topic: draft.topic,
                      settings: draft.settings.to_h)
    $redis.set(key_for(id), saved.to_h.to_json, ex: [ (at - Time.current).ceil, 1 ].max)
  end

  # @return [Saved, nil] Nil for a story, and for a post that went out or that a person canceled.
  def self.find(id)
    json = $redis.get(key_for(id))
    Saved.new(**JSON.parse(json, symbolize_names: true)) if json
  end

  # @return [Boolean]
  def self.exists?(id) = $redis.exists?(key_for(id))

  def self.delete(id) = $redis.del(key_for(id))

  def self.key_for(id) = "#{KEY_PREFIX}#{id}"
  private_class_method :key_for
end
