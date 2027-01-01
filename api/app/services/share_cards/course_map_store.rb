# The course maps in Redis: the route of each activity, the settings of the owner, and the last renders.
# It is a ShareCardStore with its own keys, thus a map and a card of one activity have separate settings.
class CourseMapStore < ShareCardStore
  PREFIX = "course_maps:".freeze

  # ⚠️ An export is some MB, and Redis has 256MB for all of the app. This is sufficient for a download and a
  # draft, one after the other.
  EXPORT_TTL = 2.minutes

  # @return [Hash] The settings that the owner changed. A new map does not start with the ones of the last map.
  def settings(id) = read_json(key("settings", id))["settings"] || {}
end
