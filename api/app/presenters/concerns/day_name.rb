# Names a day the way that a person says it, for a presenter of the admin.
module DayName
  private

  # @param date [Date]
  # @param today [Date] Today, in the timezone of the screen.
  # @return [String] For example "Today", "Saturday", "January 12", or "January 12, 2024". A weekday is
  #   less than one week away, and a day with no year is less than half a year away, thus each names one
  #   day only.
  def day_name(date, today:)
    case (date - today).to_i
    when 0 then I18n.t("admin.days.today")
    when 1 then I18n.t("admin.days.tomorrow")
    when -1 then I18n.t("admin.days.yesterday")
    when -6..6 then date.strftime("%A")
    when -180..180 then date.strftime("%B %-d")
    else date.strftime("%B %-d, %Y")
    end
  end
end
