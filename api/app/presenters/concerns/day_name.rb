# Names a day the way that a person says it, for a presenter of the admin.
module DayName
  private

  # @param date [Date]
  # @param today [Date] Today, in the timezone of the screen.
  # @return [String] For example "Today", "Saturday", or "January 12". A weekday is less than one week
  #   away, thus it names one day only.
  def day_name(date, today:)
    case (date - today).to_i
    when 0 then I18n.t("admin.days.today")
    when 1 then I18n.t("admin.days.tomorrow")
    when -1 then I18n.t("admin.days.yesterday")
    when -6..6 then date.strftime("%A")
    else date.strftime("%B %-d")
    end
  end
end
