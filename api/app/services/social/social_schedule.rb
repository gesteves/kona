# The schedule fields of a form of the Social media page: the switch, the date, the time, and the zone.
# The class that includes this keeps the parameters of the request in `@params`.
module SocialSchedule
  # The shape of the two schedule fields, as the browser sends them. ⚠️ `Time.zone.parse` reads
  # "garbage 09:00" as today at 09:00, thus the code must match the shape before it parses.
  DATE_PATTERN = /\A\d{4}-\d{2}-\d{2}\z/
  TIME_PATTERN = /\A\d{2}:\d{2}(:\d{2})?\z/

  # @return [Boolean] True when the owner opened the schedule fields.
  def scheduled? = ActiveModel::Type::Boolean.new.cast(@params[:schedule]).present?

  # The moment to schedule for.
  #
  # ⚠️ It is nil for a moment that has passed, and that draft then goes out at once.
  # `#picked_moment` is the raw value, which the validator reads.
  # @return [ActiveSupport::TimeWithZone, nil]
  def scheduled_at
    moment = picked_moment
    moment if moment && moment > Time.current
  end

  # The moment that the two fields name, in the zone that the browser sent.
  #
  # ⚠️ A date and a time carry no zone. The browser writes its own IANA id into a hidden field,
  # and `TIME_ZONE` is the fallback when that field is empty.
  # @return [ActiveSupport::TimeWithZone, nil] The moment, or nil when a field is empty or has a
  #   value that the code cannot read.
  def picked_moment
    return @picked_moment if defined?(@picked_moment)

    @picked_moment = parse_scheduled_at
  end

  # ⚠️ The field comes from the browser, thus a value that Rails does not know gives the fallback
  # and never an exception.
  # @return [String] An IANA timezone id.
  def schedule_zone
    zone = @params[:time_zone].to_s.strip
    ActiveSupport::TimeZone[zone] ? zone : TimeZoneResolver.default
  end

  private

  # @return [ActiveSupport::TimeWithZone, nil]
  def parse_scheduled_at
    return nil unless scheduled?

    date = @params[:date].to_s.strip
    time = @params[:time].to_s.strip
    return nil unless date.match?(DATE_PATTERN) && time.match?(TIME_PATTERN)

    Time.use_zone(schedule_zone) { Time.zone.parse("#{date} #{time}") }
  rescue ArgumentError
    nil
  end
end
