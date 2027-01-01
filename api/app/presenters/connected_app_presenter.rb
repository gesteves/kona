# Presents one external integration for the Connected apps page.
#
# Each integration holds its credentials in Redis, thus "connected" is a live check and not a
# stored flag. The caller gives the state, thus the view makes no service call.
class ConnectedAppPresenter
  # The icon of each app in the brands of Font Awesome. Each other app shows its initials.
  ICONS = { bluesky: "bluesky", mastodon: "mastodon", threads: "threads", instagram: "instagram", strava: "strava" }.freeze
  INITIALS = { whoop: "W", trainer_road: "TR" }.freeze

  # The apps that connect with a form of this app, and not at the other service.
  FORMS = %i[bluesky mastodon trainer_road].freeze

  attr_reader :key, :name, :description, :connect_path, :disconnect_path, :error, :impact

  # @param key [Symbol] The key of the app in ConnectedAppList, for example :trainer_road.
  # @param connected [Boolean] True if an account is connected now.
  # @param error [String, nil] The cause of a failure of a connected account, for example
  #   credentials that the service refuses. It is nil when the account works.
  # @param impact [String, nil] What stops, or will stop, while the app does not work. The Home page shows it.
  def initialize(key:, name:, description:, connected:, connect_path:, disconnect_path:, error: nil, impact: nil)
    @key = key
    @name = name
    @description = description
    @connected = connected
    @connect_path = connect_path
    @disconnect_path = disconnect_path
    @error = error
    @impact = impact
  end

  # The DOM id of the Disconnect confirmation dialog of this card.
  #
  # ⚠️ It comes from the path, and not from the name: a DOM id must never come from a translated
  # word.
  def disconnect_dialog_id
    "disconnect-#{disconnect_path.to_s.parameterize}"
  end

  # ⚠️ :error is the state that Redis cannot show: the credentials are there but the service
  # refuses them. Without it the page would show the integration as good for all time.
  #
  # There is no :unconfigured state, on purpose. `Admin::ConnectedAppsController` leaves the card of
  # an integration with no configuration off the page.
  # @return [Symbol] :disconnected, :connected, or :error.
  def state
    return :disconnected unless @connected

    @error.present? ? :error : :connected
  end

  # @return [Boolean] True for an app in the error state too, because its credentials are still there.
  def disconnectable? = state != :disconnected

  # @return [String, nil] The id of a Font Awesome icon.
  def icon = ICONS[key]

  # @return [String, nil] The letters that take the place of an icon.
  def initials = INITIALS[key]

  # @return [Boolean] True when the page has the form that connects this app.
  def form? = FORMS.include?(key)

  # @return [String] The DOM id of that form.
  def form_id = "connect-#{key.to_s.dasherize}"
end
