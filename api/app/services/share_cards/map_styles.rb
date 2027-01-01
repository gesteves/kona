# The styles of Mapbox that the maps of the admin can use.
# @see https://docs.mapbox.com/api/maps/styles/#mapbox-styles
module MapStyles
  DEFAULT = "mapbox://styles/mapbox/outdoors-v12".freeze

  # ⚠️ The value is the name of a translation in config/locales/en.yml, and not the words on the
  # screen. Use `.options` to render the dropdown.
  PRESETS = {
    "mapbox://styles/mapbox/outdoors-v12" => "outdoors",
    "mapbox://styles/mapbox/streets-v12" => "streets",
    "mapbox://styles/mapbox/light-v11" => "light",
    "mapbox://styles/mapbox/dark-v11" => "dark",
    "mapbox://styles/mapbox/satellite-v9" => "satellite",
    "mapbox://styles/mapbox/satellite-streets-v12" => "satellite_streets",
    "mapbox://styles/mapbox/navigation-day-v1" => "navigation_day",
    "mapbox://styles/mapbox/navigation-night-v1" => "navigation_night"
  }.freeze

  # @return [Hash{String=>String}] Each style URL, and the name of that style on the screen.
  def self.options = PRESETS.transform_values { |name| I18n.t("admin.share_cards.map_styles.#{name}") }
end
