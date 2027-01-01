# Presents the Story form of the Social media page.
#
# ⚠️ The caller gives the state of the account, and this class does not read it. Thus the view makes no
# service call.
class StoryPresenter
  # @return [String, nil] The name of the Instagram account.
  attr_reader :account
  # @return [Array<StoryDraft::Story>] The photos to put back after a refusal.
  attr_reader :stories
  attr_reader :date
  attr_reader :time

  # @param instagram [Instagram]
  # @param stories [Array<StoryDraft::Story>]
  # @param open [Boolean] True to open the page on this form.
  # @param scheduled [Boolean] True to open the schedule fields again.
  def initialize(instagram:, stories: [], open: false, scheduled: false, date: nil, time: nil)
    @available = instagram.configured?
    @usable = instagram.usable?
    @expired = instagram.expired?
    @account = instagram.account_label
    @stories = stories
    @open = open
    @scheduled = scheduled
    @date = date.to_s
    @time = time.to_s
  end

  # @return [Boolean] True when the app has its Meta secrets. Without them, the page has no Story form.
  def available? = @available

  # @return [Boolean] True when the account can take a story now.
  def usable? = @usable

  # @return [Boolean] True when the page shows this form, and not the form of a post.
  def open? = available? && @open

  def scheduled? = @scheduled

  # ⚠️ A story has no edit, and _action_bar.html.erb reads this of each draft.
  def at = nil

  # @return [String] The reason that the account cannot take a story.
  def notice = I18n.t("admin.social.stories.#{@expired ? "expired" : "not_connected"}")

  def max_stories = StoryDraft::MAX_STORIES
end
