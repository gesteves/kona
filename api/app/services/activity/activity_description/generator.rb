module ActivityDescription
  # Makes the description of an activity from its Intervals.icu data, corrects its name, then PUTs
  # both to the Strava copy of the activity. It controls the collection of the data, the two lines
  # that Anthropic writes, and the block functions of Composer.
  #
  # ⚠️ It reads only the name and the description from Strava, to keep the words that the owner
  # wrote there. Each line comes from Intervals.icu, TrainerRoad, WeatherKit, or Whoop, and no
  # Strava data goes to the LLM.
  class Generator
    # The start of each log line of this generator, for a grep.
    LOG_PREFIX = "Description:"

    # The activity types that can get a description: a swim, a bike ride, a run, or a ski of each
    # type. ActivityMatcher puts a nordic, an alpine, and a backcountry ski in "Skiing".
    ELIGIBLE_SPORTS = %w[Cycling Running Skiing Swimming].freeze

    # The sports that can get the planned-workout headline from the LLM, that is, the 🗓️ line.
    HEADLINE_SPORTS = %w[Cycling Running].freeze

    # The sports that can get the 🌡️ heat line. The CORE sensor is not accurate in water, and heat
    # adaptation has no effect on a ski.
    HEAT_SPORTS = %w[Cycling Running].freeze

    # The most that a planned workout can be longer than the activity, and the code still counts
    # the workout as complete. The cooldown at the end is optional, thus a ride that stops in it is
    # still the full workout.
    WORKOUT_COMPLETION_BUFFER_MINUTES = 5

    # Removes a second quick trigger for one activity. Without this, the code would use two times
    # the LLM tokens and two runs would race at the final PUT. The TTL limits the time that a
    # worker that stops holds the lock.
    LOCK_TTL = 10.minutes

    # The time before the start and after the end of an activity in which the code looks for its
    # Whoop workout.
    WHOOP_WINDOW = 1.hour

    # The time in which a race leg adds its track to the Course maps page one time only.
    RACE_TRACK_TTL = 30.days

    def initialize(intervals: Intervals.new, strava: Strava.new, whoop: Whoop.new, location: Location.new, trainer_road: nil)
      @intervals = intervals
      @strava = strava
      @whoop = whoop
      @location = location
      @trainer_road = trainer_road
    end

    # Makes the description for an activity and writes it to Strava.
    # @param activity_id [String, Integer] The Intervals.icu activity id.
    # @param lock_token [String, nil] The token of the lock. Refer to #with_dedup_lock.
    # @return [Symbol, nil] :busy when another run holds the lock of this activity. The job then
    #   runs again later.
    def generate!(activity_id, lock_token: nil)
      with_dedup_lock(activity_id, lock_token) do
        run(activity_id)
        nil
      end
    end

    # An activity is indoor when it has the trainer flag, a "virtual" activity type, or a Zwift
    # source. An indoor activity gets no weather line. `rake activity_weather:inspect` reads this.
    def self.indoor?(activity)
      activity[:trainer] == true ||
        activity[:type].to_s.downcase.include?("virtual") ||
        zwift?(activity)
    end

    # @return [Boolean] True for an activity that Zwift uploaded.
    def self.zwift?(activity) = activity[:source].to_s.casecmp("zwift").zero?

    private

    def run(activity_id)
      activity = @intervals.activity!(activity_id)
      sport = ActivityMatcher.normalize_type(activity[:type])
      race_leg = find_race_leg(activity)
      race_name = race_leg&.name
      requeue_partner(activity, race_leg)
      queue_race_track(activity, race_leg, sport)

      # A leg of a race always gets its name, and a transition gets its name and no description.
      describe = ELIGIBLE_SPORTS.include?(sport) && activity[:pool_length].blank?
      unless describe || race_name
        reason = ELIGIBLE_SPORTS.include?(sport) ? "is a pool swim" : "is not swim/bike/run/ski (type=#{activity[:type] || 'unknown'})"
        log_info("activity #{activity_id} #{reason} — skipping")
        return
      end

      # ⚠️ Stop before the LLM calls. An activity with no Strava copy cannot take a description, and
      # the Strava webhook starts a new run when the copy arrives.
      strava_id = activity[:strava_id].presence
      if strava_id.nil?
        log_info("activity #{activity_id} has no Strava id yet — skipping")
        return
      end
      unless @strava.connected?
        log_info("Strava is not connected — skipping activity #{activity_id}")
        return
      end

      # The owner writes in Strava, and Intervals.icu gets that text only after a sync. Thus the
      # headline and the name come from Strava.
      current = @strava.activity(strava_id)

      description = compose_description(activity, sport, current) if describe
      # ⚠️ The race name wins over a name that the owner typed: a race leg has one correct name.
      name = race_name || Composer.clean_name(current[:name])

      fields = {}
      fields[:name] = name if name.present? && name != current[:name]
      # ⚠️ No PUT of a text that Strava already has. The second run of an activity often makes the
      # same description.
      fields[:description] = description if description.present? && !same_text?(description, current[:description])

      if fields.empty?
        log_info("activity #{activity_id}: nothing to write — skipping")
        return
      end

      @strava.update_activity!(strava_id, **fields)
      log_info("activity #{activity_id} (Strava #{strava_id}): updated #{fields.keys.join(', ')}")
    end

    # @param current [Hash] The name and the description of the Strava copy.
    # @return [String, nil]
    def compose_description(activity, sport, current)
      swim = sport == "Swimming"
      # The lines of a Zwift activity go at the top of the stat lines, and not in the headline.
      zwift = self.class.zwift?(activity)
      Composer.compose(
        headline: Composer.headline(current[:description], zwift: zwift),
        zwift: (Composer.zwift_lines(current[:description]) if zwift),
        planned: planned_summary_line(activity, sport, current),
        weather: weather_line(activity),
        water_temp: water_temp_line(activity, swim),
        power: Composer.power_block(activity),
        heat: heat_line(activity, sport),
        whoop: Composer.whoop_block(whoop_strain(activity, swim), swim: swim)
      )
    end

    # The race name of an activity on race day. Refer to RaceLeg. A triathlon comes from
    # TrainerRoad, for example "<race> – T1", and a running race comes from the Intervals.icu
    # calendar, as the race name alone. The code lists the activities of the date on a race day
    # only.
    # ⚠️ With no TrainerRoad calendar, no activity gets a race name or a race track. This includes a
    # running race, whose name does not come from TrainerRoad.
    # @return [RaceLeg::Leg, nil] Nil on each other day, and when a source fails.
    def find_race_leg(activity)
      date = activity_date(activity)
      return if date.nil?

      swallow("race name") do
        next unless trainer_road.connected?

        race_name = trainer_road.race_name(date)
        if race_name
          day = @intervals.activities!(oldest: date, newest: date)
          next RaceLeg.find(activity, day_activities: day, race_name: race_name)
        end

        next unless ActivityMatcher.normalize_type(activity[:type]) == "Running"

        races = @intervals.race_events(date)
        next if races.empty?

        day = @intervals.activities!(oldest: date, newest: date)
        RaceLeg.run_race(activity, day_activities: day, races: races)
      end
    end

    # The two legs of a race in separate files arrive at different times, thus the first one ran
    # before the second one existed and got no race name. The second one queues it again, one time.
    # ⚠️ The key holds the pair, thus the run that the queue starts does not queue this leg again.
    def requeue_partner(activity, race_leg)
      return if race_leg&.partner_id.nil?

      key = "activity:race_pair:#{[ activity[:id], race_leg.partner_id ].map(&:to_s).sort.join(':')}"
      ActivityDescriptionJob.perform_async(race_leg.partner_id) if $redis.set(key, "1", nx: true, ex: 1.day.to_i)
    end

    # Adds the GPS track of a race leg to the Course maps page, one time for each activity. Refer to
    # RaceTrackJob. A transition and an indoor leg get no track.
    # ⚠️ The key stays for RACE_TRACK_TTL. Thus a later run does not add a track again after the
    # owner deleted it.
    def queue_race_track(activity, race_leg, sport)
      return if race_leg.nil? || RaceLeg.transition?(activity) || self.class.indoor?(activity)
      return unless activity[:stream_types]&.include?("latlng") && MapboxTileset.configured?

      key = "activity:race_track:#{activity[:id]}"
      RaceTrackJob.perform_async(activity[:id].to_s, race_leg.name, sport) if $redis.set(key, "1", nx: true, ex: RACE_TRACK_TTL.to_i)
    end

    # @return [Boolean] True when two texts are the same, with no regard to the line ends and to the
    #   space at each end.
    def same_text?(a, b)
      a.to_s.gsub("\r\n", "\n").strip == b.to_s.gsub("\r\n", "\n").strip
    end

    # The strain of the Whoop workout that matches the activity, for the 🔥 line. The code asks
    # Whoop at each run, thus the Strava trigger and the Whoop trigger give the same line.
    # @return [Float, nil] Nil for a swim, with no Whoop connection, or with no match.
    def whoop_strain(activity, swim)
      return if swim
      return unless @whoop.configured? && @whoop.connected?

      start = ActivityMatcher.start_time(activity)
      return if start.nil?

      duration = (activity[:elapsed_time] || activity[:moving_time]).to_i.seconds
      swallow("Whoop strain") do
        workouts = @whoop.workouts_between(start - WHOOP_WINDOW, start + duration + WHOOP_WINDOW)
        workouts.find { |workout| ActivityMatcher.matches?(activity, workout) }&.dig(:strain)
      end
    end

    # The 🗓️ planned-workout summary, which the LLM writes from the description of the workout. The
    # workout comes from TrainerRoad, or from the Intervals.icu calendar when TrainerRoad has no
    # match. An activity that is too short for the workout gets no headline. This applies to a bike
    # ride and to a run only.
    # ⚠️ When the LLM fails, the line that Strava has stays. Without this, a second run would delete
    # a good line.
    # @param current [Hash] The name and the description of the Strava copy.
    # @return [String, nil]
    def planned_summary_line(activity, sport, current)
      return unless HEADLINE_SPORTS.include?(sport)

      workout = trainer_road_workout(activity, sport, current[:name]) || paired_workout(activity, sport)
      return if workout.nil? || workout[:description].blank?
      return unless completed?(activity, workout)

      swallow("planned summary") { Llm.planned_summary(workout[:description]) }.presence ||
        Composer.planned_summary(current[:description])
    end

    # The one TrainerRoad workout whose name is in a name of the activity, with the same characters
    # and the same case.
    # ⚠️ It reads the Strava name and the Intervals.icu name. Intervals.icu keeps the name of the
    # first upload that it gets, thus the two names can be different.
    # @return [Hash, nil] Nil with no match, and with more than one match.
    def trainer_road_workout(activity, sport, strava_name)
      names = [ strava_name, activity[:name] ].compact_blank.uniq
      return if names.empty?

      matches = planned_workouts_for(activity).select do |workout|
        workout[:sport].present? &&
          ActivityMatcher.compatible_types?(sport, workout[:sport]) &&
          workout[:name].present? &&
          names.any? { |name| name.include?(workout[:name]) }
      end
      return matches.first if matches.one?

      if matches.empty?
        log_info("no TR planned workout name appears in activity names #{names.inspect}")
      else
        log_warn("ambiguous TR name match for activity names #{names.inspect}: #{matches.map { |m| m[:name] }.join(', ')} — refusing to pick")
      end
      nil
    end

    # The workout of the Intervals.icu calendar that Intervals.icu paired with the activity.
    # ⚠️ It does not compare the names. A planned run has a general name, for example "Long Run", and
    # Garmin gives an outdoor run the name of its location.
    # @return [Hash, nil] Nil with no pair, with a pair of a different sport, and when the fetch
    #   fails.
    def paired_workout(activity, sport)
      event_id = activity[:paired_event_id]
      if event_id.blank?
        log_info("activity #{activity[:id]} has no paired Intervals.icu workout")
        return
      end

      workout = swallow("Intervals.icu planned workout") { @intervals.planned_workout(event_id) }
      workout if workout && ActivityMatcher.compatible_types?(sport, workout[:sport])
    end

    # Tells if the activity is long enough to be the full planned workout. An activity that is
    # longer is fine: the athlete continued after the workout ended. It gives true when either
    # duration is absent, thus a workout with no duration keeps its headline.
    def completed?(activity, workout)
      planned_minutes = workout[:duration_minutes]
      actual_seconds = activity[:moving_time] || activity[:elapsed_time]
      return true if planned_minutes.nil? || actual_seconds.nil?
      return true if actual_seconds >= (planned_minutes - WORKOUT_COMPLETION_BUFFER_MINUTES) * 60

      log_info("activity #{activity[:id]} is #{(actual_seconds / 60.0).round} min against the #{planned_minutes} min workout #{workout[:name].inspect} — no headline")
      false
    end

    # @return [Array<Hash>] The planned workouts for the local date of the activity. It is empty
    #   when there is no feed in the configuration or when the fetch fails. Thus a calendar with a
    #   problem removes only this line.
    def planned_workouts_for(activity)
      swallow("TrainerRoad planned workouts", fallback: []) do
        date = activity_date(activity)
        next [] if date.nil?

        trainer_road.planned_workouts(date) || []
      end
    end

    def trainer_road
      @trainer_road ||= TrainerRoad.new(@location.time_zone)
    end

    # The weather line ("{emoji} {sentence}"), from WeatherKit over the full GPS track. The emoji
    # comes from the condition, and WeatherSentence writes the words. An indoor activity never gets
    # one.
    # @return [String, nil]
    def weather_line(activity)
      return if self.class.indoor?(activity)

      weather = nil
      summary = swallow("weather summary") do
        streams = @intervals.activity_streams(activity[:id], types: %w[latlng time])
        weather = Weather.new(activity, streams, unit: @intervals.temperature_unit, headwind: Weather.headwind?(activity), intervals: @intervals)
        weather.summary
      end
      return if summary.nil?

      # The LLM joins the condition facts. With no answer, the code writes the words.
      changing = summary[:conditions] && swallow("weather conditions") { Llm.weather_conditions(summary[:conditions]) }
      sentence = swallow("weather sentence") { WeatherSentence.call(summary, changing) }
      return if sentence.blank?

      [ weather.emoji, sentence ].compact.join(" ")
    end

    # The 💧 water-temperature line, for an open-water swim only, from the temperature stream of
    # the activity.
    # @return [String, nil]
    def water_temp_line(activity, swim)
      return unless swim
      return unless activity[:stream_types]&.include?("temp")

      samples = stream_data(activity[:id], "temp")
      return if samples.blank?

      Composer.water_temp_block(median(samples), unit: @intervals.temperature_unit)
    end

    # The 🌡️ heat line: the heat-adaptation score of the day.
    # @return [String, nil] Nil for a sport that is not in HEAT_SPORTS.
    def heat_line(activity, sport)
      return unless HEAT_SPORTS.include?(sport)

      date = activity_date(activity)
      score = date && @intervals.wellness(date)&.dig(:CoreHeatAdaptationScore)

      Composer.heat_block(heat_adaptation_score: score)
    end

    # @return [Array<Numeric>, nil] The numeric samples of the stream with that name.
    def stream_data(activity_id, type)
      streams = @intervals.activity_streams(activity_id, types: [ type, "time" ])
      stream = Array(streams).find { |candidate| candidate[:type] == type }
      stream&.dig(:data)&.compact&.select { |value| value.is_a?(Numeric) }
    end

    def median(values)
      return if values.blank?

      sorted = values.sort
      middle = sorted.length / 2
      sorted.length.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2.0
    end

    # The local calendar date of the activity. start_date_local is already in the time of the
    # athlete.
    #
    # ⚠️ This accepts nil, on purpose. heat_line calls this outside `swallow`. Thus a raise for an
    # activity with no start_date_local would stop the full run, at each retry of the job.
    # @return [Date, nil]
    def activity_date(activity)
      local = activity[:start_date_local]
      return if local.blank?

      Date.parse(local[0, 10])
    rescue ArgumentError, TypeError
      nil
    end

    # Runs a step that can fail, and it catches each failure. Thus one source with a problem
    # removes only its own line, and not the full description.
    # ⚠️ It is not UpstreamIsolation#safely: it writes its log line with LOG_PREFIX, thus a search
    # of the log for one run finds each step that failed.
    # @param label [String] The name of the step, for the log line and for Bugsnag.
    # @param fallback [Object] The value to return when the block raises: nil for a line that goes
    #   away, or [] for a collection.
    def swallow(label, fallback: nil)
      yield
    rescue StandardError => e
      log_warn("#{label} failed: #{e.message}")
      ErrorReporter.report_upstream(e, service: "ActivityDescription", context: label)
      fallback
    end

    # Runs the block when no other run holds the lock of this activity.
    #
    # ⚠️ A second run gives :busy, and it does not skip. The Strava webhook and the Whoop webhook
    # can arrive close together, and the run that comes second can be the one with the Whoop strain.
    # ⚠️ The token lets a RETRY of the same job enter its own lock. A process that dies leaves
    # the lock for LOCK_TTL, and the retry comes some seconds later: without the token it would
    # read the lock as another run.
    # ⚠️ The release deletes the lock only when it still holds this token. A run that is longer
    # than LOCK_TTL has no lock any more, and the key can then belong to a different run.
    # @return [Object, Symbol] The value of the block, or :busy.
    def with_dedup_lock(activity_id, token)
      key = "activity:description_lock:#{activity_id}"
      token = token.presence || "1"
      unless $redis.set(key, token, nx: true, ex: LOCK_TTL.to_i) || $redis.get(key) == token
        log_info("activity #{activity_id}: another run holds the lock — trying again later")
        return :busy
      end

      begin
        yield
      ensure
        $redis.del(key) if $redis.get(key) == token
      end
    end

    def log_info(message)
      Rails.logger.info("#{LOG_PREFIX} #{message}")
    end

    def log_warn(message)
      Rails.logger.warn("#{LOG_PREFIX} #{message}")
    end
  end
end
