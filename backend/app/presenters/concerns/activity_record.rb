# The state of the data of one activity, for the page of a card and of a course map. The class that
# includes this sets @status, @error, and @data from a record of ShareCardStore#activity.
module ActivityRecord
  def ready? = @data.present?

  def failed? = @status == "failed"

  def processing? = !ready? && !failed?

  def error = I18n.t("admin.share_cards.errors.#{@error}")

  # @return [String] The unit of the hidden distance.
  def distance_unit = @data["unit"] == "imperial" ? "ft" : "m"
end
