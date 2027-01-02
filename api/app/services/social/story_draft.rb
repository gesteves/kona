# One draft of the Story form of the Social page: the photos in order, how the owner framed each
# one, and the schedule. `#error` refuses a draft that cannot go out.
class StoryDraft
  include SocialSchedule

  # The most photos of one draft. Meta has no carousel for stories, thus each photo is a story.
  MAX_STORIES = 20

  # The most characters of a comment in the Instagram app. The API documents no limit.
  MAX_COMMENT = 2_200

  # One photo: its id in SocialPhotos, its framing (refer to StoryImage::Frame), and the comment that
  # goes on its story.
  Story = Data.define(:photo, :zoom, :x, :y, :comment) do
    def initialize(photo: "", zoom: nil, x: nil, y: nil, comment: nil) = super
  end

  # @param params [ActionController::Parameters] The parameters of the request.
  def initialize(params)
    @params = params
  end

  # Each photo, in order. A tile whose upload is not complete sends an empty id, and this drops it.
  #
  # ⚠️ Rails starts a new hash when a key repeats, thus each tile must render the same fields in the same
  # order.
  # @return [Array<Story>]
  def stories
    @stories ||= Array(@params[:stories]).filter_map do |story|
      next unless story.is_a?(ActionController::Parameters) || story.is_a?(Hash)
      next unless SocialPhotos.id?(story[:photo])

      Story.new(photo: story[:photo], comment: comment_of(story), **%i[zoom x y].index_with { |name| Float(story[name].to_s, exception: false) })
    end
  end

  # @return [Array<String>] The id of each photo.
  def photo_ids = stories.map(&:photo)

  # @return [String, nil] The reason to refuse, or nil when the draft is good.
  def error
    return t("stories.errors.empty") if stories.empty?
    return t("stories.errors.too_many", count: MAX_STORIES) if stories.length > MAX_STORIES
    return t("stories.errors.long_comment", count: MAX_COMMENT) if stories.any? { |story| story.comment.to_s.length > MAX_COMMENT }
    return t("errors.photo_missing.single") unless photo_ids.all? { |id| SocialPhotos.new.exists?(id) }

    t("errors.no_moment") if scheduled? && picked_moment.nil?
  end

  # @param key [String] A value that is different for each submit.
  # @return [Array<Hash>] The argument of InstagramStoriesPostJob.
  def payload(key)
    stories.each_with_index.map { |story, index| { "key" => "#{key}-#{index}", **story.to_h.transform_keys(&:to_s) } }
  end

  private

  # ⚠️ A form sends each line break as two characters.
  # @return [String, nil] The comment as the owner typed it, or nil for none.
  def comment_of(story) = story[:comment].to_s.scrub.gsub("\r\n", "\n").strip.presence

  def t(key, **options) = I18n.t("admin.social.#{key}", **options)
end
