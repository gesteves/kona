# The settings of one draft of the Social page, for each network: who can see it, reply to it, and quote
# it. They apply to the whole thread, and each new draft starts from DEFAULTS.
#
# The topic of Threads is in the same dialog of the page, but it is a field of `SocialDraft`.
class SocialSettings
  # Who can reply at Bluesky. "some" reads the `who` list.
  BLUESKY_REPLIES = %w[anyone some nobody].freeze

  # The setting of each network. ⚠️ Each one that differs from these goes in the payload of a job, and a
  # job with no setting posts with these. `who` counts only while `reply` is "some".
  DEFAULTS = {
    "bluesky" => { "reply" => "anyone", "who" => %w[followers], "quotes" => true },
    "mastodon" => { "visibility" => Mastodon::DEFAULT_VISIBILITY, "quotes" => "public" },
    "threads" => { "reply" => "everyone", "review" => false, "instagram" => false }
  }.freeze

  # The values that each setting with a list takes.
  OPTIONS = {
    "bluesky" => { "reply" => BLUESKY_REPLIES, "who" => Bluesky::REPLY_RULES.keys },
    "mastodon" => { "visibility" => Mastodon::VISIBILITIES, "quotes" => Mastodon::QUOTE_POLICIES },
    "threads" => { "reply" => Threads::REPLY_CONTROLS }
  }.freeze

  # What a switch sends, and what a ScheduledDraft holds.
  FLAGS = { "1" => true, "true" => true, "0" => false, "false" => false }.freeze

  # @param raw [ActionController::Parameters, Hash, nil] The `settings` of the form or of a
  #   ScheduledDraft. ⚠️ A setting that is absent gets its default, thus an old draft still opens.
  def initialize(raw = nil)
    raw = hash_of(raw)
    @values = DEFAULTS.to_h { |network, defaults| [ network, read(hash_of(raw[network]), defaults) ] }
  end

  # @param network [String] A network key.
  # @param name [String] A key of its DEFAULTS.
  # @return [String, Boolean, Array<String>]
  def value(network, name) = @values.fetch(network).fetch(name)

  # @return [Hash{String => Hash}] For a ScheduledDraft.
  def to_h = @values

  # @return [Boolean] True when each value is one that the page offers.
  def valid?
    @values.all? do |network, values|
      values.all? do |name, value|
        options = OPTIONS[network][name]
        options ? (Array(value) - options).empty? : [ true, false ].include?(value)
      end
    end
  end

  # @return [Boolean] True when Bluesky takes replies from some people, and the owner selected nobody.
  def no_repliers? = value("bluesky", "reply") == "some" && value("bluesky", "who").empty?

  # @return [Boolean] True when Mastodon lets nobody quote the post, whatever the setting says.
  def quotes_locked? = value("mastodon", "visibility") == "private"

  # The settings of one post of the thread, for the job of one network.
  # @param network [String] A network key.
  # @param first [Boolean] True for the first post of the thread.
  # @return [Hash{String => Object}] The keys that the job reads. Empty for the defaults of Bluesky and
  #   Threads.
  def payload(network, first:)
    case network
    when "bluesky" then bluesky_payload(first)
    when "mastodon"
      { "visibility" => value("mastodon", "visibility"),
        "quote_policy" => quotes_locked? ? "nobody" : value("mastodon", "quotes") }
    when "threads" then threads_payload(first)
    else {}
    end
  end

  private

  def bluesky_payload(first)
    payload = {}
    # ⚠️ The threadgate belongs to the root of the thread. An empty list means that nobody can reply.
    if first && value("bluesky", "reply") != "anyone"
      payload["replies"] = value("bluesky", "reply") == "some" ? value("bluesky", "who") : []
    end
    payload["quotes"] = false unless value("bluesky", "quotes")
    payload
  end

  # ⚠️ The reply settings go on each post of the thread. Meta does not say if a reply inherits them from
  # its root, and without them a later post could be open to anyone.
  def threads_payload(first)
    payload = {}
    payload["reply_control"] = value("threads", "reply") if value("threads", "reply") != "everyone"
    payload["review_replies"] = true if value("threads", "review")
    payload["share_to_instagram"] = true if first && value("threads", "instagram")
    payload
  end

  # ⚠️ The browser sends nothing for a checkbox that is not ticked. Thus a `who` that is absent is empty
  # when the other settings of that network are there.
  def read(raw, defaults)
    defaults.to_h do |name, default|
      value = raw[name]
      value = case default
      when Array then raw.empty? ? default : Array(value).map(&:to_s).compact_blank.uniq
      when String then value.nil? ? default : value.to_s
      else value.nil? ? default : FLAGS.fetch(value.to_s, value)
      end
      [ name, value ]
    end
  end

  # @return [Hash] Empty for a value that is not a hash, for example a request that a person wrote.
  def hash_of(value)
    value = value.to_unsafe_h if value.is_a?(ActionController::Parameters)
    value.is_a?(Hash) ? value.deep_stringify_keys : {}
  end
end
