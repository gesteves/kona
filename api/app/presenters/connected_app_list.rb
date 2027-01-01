# The apps of the Connected apps page, in order. The Home page reads the same list, thus the two
# pages cannot say different things about one app.
#
# ⚠️ Each value here comes from Redis or from the environment, and no app makes a request. Both
# pages render on each load, thus a fetch would put an upstream failure in the path of the
# navigation.
class ConnectedAppList
  include Rails.application.routes.url_helpers

  # The sections of the page, and the apps of each one.
  SECTIONS = { "posting" => %i[bluesky mastodon threads instagram], "training" => %i[strava whoop trainer_road] }.freeze

  # ⚠️ An app is in the list only when its integration can operate. Whoop, Threads, Instagram,
  # and Strava need credentials in the environment, thus without those their method gives nil and no app
  # offers an action that cannot work. For Bluesky, Mastodon, and TrainerRoad the credentials are
  # the connection, thus those apps are always here and the list is never empty.
  # @return [Array<ConnectedAppPresenter>]
  def all
    @all ||= [ bluesky_app, instagram_app, mastodon_app, strava_app, threads_app, trainer_road_app, whoop_app ].compact
  end

  # @return [Hash{String => Array<ConnectedAppPresenter>}] The apps of each section. An app that does not
  #   work is not here, because it is in #needing_attention.
  def sections
    working = all - needing_attention
    SECTIONS.transform_values { |keys| keys.filter_map { |key| working.find { |app| app.key == key } } }.reject { |_, apps| apps.empty? }
  end

  # @return [Array<ConnectedAppPresenter>] The apps that are connected but do not work.
  def needing_attention
    all.select { |app| app.state == :error }
  end

  private

  def bluesky_app = build(:bluesky, StandardSite.new, connect_path: bluesky_connection_path)

  def mastodon_app = build(:mastodon, Mastodon.new, connect_path: mastodon_connection_path)

  def trainer_road_app = build(:trainer_road, TrainerRoad.new, connect_path: trainer_road_connection_path)

  def strava_app
    service = Strava.new
    return unless service.configured?

    build(:strava, service, connect_path: strava_authorize_path, disconnect_path: strava_connection_path,
         impact: I18n.t("admin.connected_apps.strava.impact")) do
      refresh_error_message(:strava, service.refresh_error)
    end
  end

  def threads_app
    service = Threads.new
    return unless service.configured?

    build(:threads, service, connect_path: threads_authorize_path, disconnect_path: threads_connection_path,
         impact: meta_impact(service)) do
      meta_error_message(:threads, service)
    end
  end

  def instagram_app
    service = Instagram.new
    return unless service.configured?

    build(:instagram, service, connect_path: instagram_authorize_path, disconnect_path: instagram_connection_path,
         impact: meta_impact(service)) do
      meta_error_message(:instagram, service)
    end
  end

  def whoop_app
    service = Whoop.new
    return unless service.configured?

    build(:whoop, service, connect_path: whoop_authorize_path, disconnect_path: whoop_connection_path,
         impact: I18n.t("admin.connected_apps.whoop.impact")) do
      refresh_error_message(:whoop, service.refresh_error)
    end
  end

  # One app of the page. The name and the summary come from the locale file, below the key.
  # @param key [Symbol] The key of the app in `admin.networks` and `admin.connected_apps.summary`.
  # @param service [#connected?, #account_label] The service of the app.
  # @param disconnect_path [String] The same path as `connect_path` for an app with a form.
  # @param impact [String, nil] What stops, or will stop, while the app does not work.
  # @yieldreturn [String, nil] The error sentence of a connected app. The block runs only for a
  #   connected app.
  # @return [ConnectedAppPresenter]
  def build(key, service, connect_path:, disconnect_path: connect_path, impact: nil)
    connected = service.connected?

    ConnectedAppPresenter.new(
      key: key,
      name: I18n.t("admin.networks.#{key}"),
      description: app_description(key, connected: connected, account: service.account_label),
      connected: connected,
      connect_path: connect_path,
      disconnect_path: disconnect_path,
      error: (yield if connected && block_given?),
      impact: impact
    )
  end

  # ⚠️ The page must say two things: that a refresh was refused, while the token is still good,
  # and that the token expired. An expired token of Meta needs a new authorization, and
  # `connected?` stays true with that token in the store.
  # @param key [Symbol] :threads or :instagram.
  # @param service [MetaAccount]
  # @return [String, nil] A sentence for the page, or nil when the connection works.
  def meta_error_message(key, service)
    return unless service.connected?

    if service.expired?
      # ⚠️ Two complete keys, and not one sentence with a fragment in the middle of it. The date
      # is optional, thus the code selects a whole sentence.
      date = formatted_date(service.expires_at)
      if date
        I18n.t("admin.connected_apps.#{key}.expired_on", date: date)
      else
        I18n.t("admin.connected_apps.#{key}.expired")
      end
    else
      refresh_error_message(key, service.refresh_error)
    end
  end

  # A token that Meta refused to refresh is good until it expires.
  # @param service [MetaAccount]
  # @return [String]
  def meta_impact(service) = I18n.t("admin.connected_apps.meta_impact.#{service.expired? ? "expired" : "refused"}")

  # The one line of an app: what the integration does, and its account when one is connected and known.
  #
  # ⚠️ Each `account` here comes from Redis, and no app makes a request to name its account. The
  # page renders on each load of the admin, thus a fetch would put an upstream failure in the path
  # of the navigation.
  # @param key [Symbol] The key of the app.
  # @param account [String, nil] The name of that account, in the form of its own service.
  def app_description(key, connected:, account:)
    return I18n.t("admin.connected_apps.summary.#{key}") unless connected && account.present?

    I18n.t("admin.connected_apps.account.#{key}", account: account)
  end

  # Whoop, Threads, Instagram, and Strava each keep their tokens in Redis after the service refuses them.
  # Thus `connected?` alone cannot show whether an integration works, and the scheduled refresh
  # job would continue to fail, and the page would show no error.
  # @param key [Symbol] The key of the app.
  # @param error [Hash, nil] The `{ code:, at: }` of the last refused refresh.
  # @return [String, nil] A sentence for the page, or nil when the last refresh was successful.
  def refresh_error_message(key, error)
    return if error.blank?

    date = formatted_date(Time.zone.parse(error[:at].to_s))
    I18n.t("admin.connected_apps.refresh_error.#{date ? 'on_date' : 'plain'}",
           name: I18n.t("admin.networks.#{key}"), code: error[:code], date: date,
           consequence: I18n.t("admin.connected_apps.#{key}.consequence"))
  end

  # @return [String, nil] The date to name in a sentence, or nil with no time.
  def formatted_date(time)
    time&.in_time_zone&.strftime("%B %-e, %Y at %-I:%M %p %Z")
  end
end
