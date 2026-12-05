# The cards of the admin Home page: one card for each part of the admin that can need the owner, in
# the order of the nav.
#
# ⚠️ Each value comes from Redis or from the environment. Home is the destination of each sign-in,
# thus a request to another service here would put its failure in the path of the sign-in.
class HomePresenter
  include Rails.application.routes.url_helpers

  # One card. `attention` is true when the owner must act, and the view then gives the button the
  # accent.
  Card = Data.define(:title, :status, :action, :path, :icon, :attention)

  # @param quarantine_count [Integer] The number of messages in the spam quarantine.
  # @param apps [ConnectedAppList]
  # @param uploads_processing [Integer] The number of media uploads that still publish.
  # @param tracks_processing [Integer] The number of course-map tracks that still publish.
  def initialize(quarantine_count:, apps:, uploads_processing:, tracks_processing:)
    @quarantine_count = quarantine_count.to_i
    @apps = apps
    @uploads_processing = uploads_processing.to_i
    @tracks_processing = tracks_processing.to_i
  end

  # @return [Array<Card>]
  def cards
    [ uploads_card, tracks_card, spam_card, apps_card ]
  end

  private

  def uploads_card
    status = @uploads_processing.positive? ? t("uploads.processing", count: @uploads_processing) : t("uploads.idle")
    Card.new(title: I18n.t("admin.pages.contentful_uploads"), status: status, action: t("uploads.action"),
             path: contentful_uploads_path, icon: "images", attention: false)
  end

  def tracks_card
    status = @tracks_processing.positive? ? t("tracks.processing", count: @tracks_processing) : t("tracks.idle")
    Card.new(title: I18n.t("admin.pages.course_maps"), status: status, action: t("tracks.action"),
             path: course_maps_path, icon: "map", attention: false)
  end

  def spam_card
    waiting = @quarantine_count.positive?
    status = waiting ? t("spam.waiting", count: @quarantine_count) : t("spam.empty")
    Card.new(title: I18n.t("admin.pages.spam"), status: status, action: t("spam.action"),
             path: spam_path, icon: "envelopes-bulk", attention: waiting)
  end

  def apps_card
    broken = @apps.needing_attention
    connected = @apps.connected_count

    status = if broken.any?
      t("apps.attention", count: broken.size, names: broken.map(&:name).to_sentence)
    elsif connected.zero?
      t("apps.none")
    else
      t("apps.connected", count: connected)
    end

    Card.new(title: I18n.t("admin.pages.connected_apps"), status: status, action: t("apps.action"),
             path: connected_apps_path, icon: "plug", attention: broken.any?)
  end

  # ⚠️ This class has no view context, thus it calls `I18n.t` and not the bare `t` of a view.
  def t(key, **options)
    I18n.t("admin.home.show.#{key}", **options)
  end
end
