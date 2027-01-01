# Presents one course map as the subject of its page.
class CourseMapPresenter
  include ActivityRecord

  attr_reader :id

  # @param record [Hash] The record of CourseMapStore#activity.
  # @param settings [Hash] The stored settings, or the settings of the request.
  def initialize(id:, record:, settings:)
    @id = id
    @status = record["status"]
    @error = record["error"]
    @data = record["data"]
    @settings = CourseMapSettings.new(settings)
  end

  # @return [String] The title of the activity, or a general name before the data.
  def page_title = ready? ? @data["title"] : I18n.t("admin.course_maps.show.title")

  def setting(key) = @settings[key]

  def map? = @data["route"].any?

  # @return [String] The reason that there is no map.
  def no_map = I18n.t("admin.course_maps.show.#{@data["zwift_without_map"] ? "no_world" : "no_gps"}")
end
