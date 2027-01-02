# One world of Zwift, from config/zwift_worlds.yml: its name, its map image, and the bounds of that
# image. The coordinates of an activity in Zwift tell its world.
ZwiftWorld = Data.define(:name, :image, :northwest, :southeast, :turned, :run_shift) do
  # @param turned [Boolean] True when the image is a quarter turn clockwise from north.
  # @param run_shift [Float] The degrees of latitude to add to the positions of a run.
  def initialize(turned: false, run_shift: 0.0, **) = super

  # @return [Array<ZwiftWorld>]
  def self.all
    @all ||= YAML.load_file(Rails.root.join("config/zwift_worlds.yml"), symbolize_names: true).map { |world| new(**world) }.freeze
  end

  # @return [ZwiftWorld, nil] The world that holds a position.
  def self.at(latitude, longitude)
    all.find { |world| world.cover?(latitude, longitude) }
  end

  # @return [ZwiftWorld, nil]
  def self.named(name) = all.find { |world| world.name == name }

  def cover?(latitude, longitude)
    latitude.between?(southeast[0], northwest[0]) && longitude.between?(northwest[1], southeast[1])
  end

  # Puts the route of a run on the roads of the map.
  # @param route [Array<Array(Float, Float, Float)>] From ShareCardRoute.build.
  # @return [Array<Array(Float, Float, Float)>]
  def align(route) = run_shift.zero? ? route : route.map { |latitude, *rest| [ latitude + run_shift, *rest ] }

  # @return [Array(Float, Float)] A position as a share of the width and of the height of the image.
  def project(latitude, longitude)
    x = (longitude - northwest[1]) / (southeast[1] - northwest[1])
    y = (northwest[0] - latitude) / (northwest[0] - southeast[0])
    turned ? [ 1 - y, x ] : [ x, y ]
  end
end
