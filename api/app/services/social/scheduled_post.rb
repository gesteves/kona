require "sidekiq/api"

# One post or one story that waits in the scheduled set of Sidekiq, for the Home page.
#
# A post to three networks is three jobs. The three have the same key for the same post of the thread,
# thus that key makes them one ScheduledPost.
#
# ⚠️ `SortedEntry#delete` gives the count of Redis, and 0 is true in Ruby. Thus the code compares it
# with 1. Without that, a job that the poller of Sidekiq took a moment before would post two times.
class ScheduledPost
  # The name of each job class, and its network. The story job has no network.
  JOBS = SocialNetwork.all.to_h { |network| [ network.job.name, network ] }
                      .merge(InstagramStoriesPostJob.name => nil).freeze

  # @return [String] The key of the first post of the thread, or of the first story.
  attr_reader :id

  # @return [Array<ScheduledPost>] The next one to go out is first.
  def self.all
    entries = Sidekiq::ScheduledSet.new.select { |entry| JOBS.key?(entry.klass) && key_of(entry).present? }
    entries.group_by { |entry| key_of(entry) }.map { |id, group| new(id, group) }.sort_by(&:at)
  end

  # @return [ScheduledPost, nil] Nil when it went out already, or when a person canceled it.
  def self.find(id) = all.find { |post| post.id == id }

  # @return [String, nil]
  def self.key_of(entry) = Array(entry.args.first).first.try(:[], "key")
  private_class_method :key_of

  # @param id [String]
  # @param entries [Array<Sidekiq::SortedEntry>] One job for each network, or the job of the story.
  def initialize(id, entries)
    @id = id
    @entries = entries.sort_by { |entry| JOBS.keys.index(entry.klass) }
  end

  # @return [Time]
  def at = @entries.first.at

  def story? = JOBS[@entries.first.klass].nil?

  # @return [Array<String>] The name of each network.
  def networks
    @entries.map { |entry| JOBS[entry.klass]&.name || I18n.t("admin.networks.instagram") }
  end

  # The words of the first post, as the first network gets them. A Markdown link shows its words only.
  # @return [String] It is the link for a post with no words, and it is empty for a post of photos.
  def text
    return "" if story?

    MarkdownLinks.parse(items.first["text"].to_s).text.presence || items.first["link"].to_s
  end

  # @return [Integer] The photos of the first post, or of the story.
  def photo_count = story? ? items.length : Array(items.first["photos"]).length

  # @return [Boolean] True when the Social page can open its draft again.
  def editable? = ScheduledDraft.exists?(id)

  # Removes the jobs of a post that an edit replaces.
  # @return [Array<String>] The key of each network whose job was still there. Each other network has
  #   the post already.
  def withdraw = take.map { |entry| JOBS[entry.klass].key }

  # Removes each job from the scheduled set.
  # @return [Boolean] False when each job was already gone.
  def cancel = take.any?

  # Posts it now.
  #
  # ⚠️ Each post gets a new key, because Bluesky dates a post from its key. With the old key, the post
  # would have a date in the future. All the networks get the same new keys.
  # @return [Boolean] False when each job was already gone.
  def post_now
    taken = take
    keys = items.each_index.map { |index| Bluesky.new_tid(Time.now + (index / 1000r)) } unless story?
    taken.each do |entry|
      payload = entry.args.first
      payload = payload.each_with_index.map { |post, index| post.merge("key" => keys[index]) } if keys
      entry.klass.constantize.perform_async(payload)
    end
    taken.any?
  end

  private

  # @return [Array<Hash>] The posts of the thread, or the stories.
  def items = @entries.first.args.first

  # Removes the jobs and the draft.
  # @return [Array<Sidekiq::SortedEntry>] The jobs that this call removed.
  def take
    ScheduledDraft.delete(id)
    @entries.select { |entry| entry.delete == 1 }
  end
end
