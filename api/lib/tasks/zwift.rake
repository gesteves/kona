namespace :zwift do
  desc "Adds a job for each Zwift activity of the past 30 days, which fills in its ZwiftRoute and " \
       "ZwiftWorld fields in Intervals.icu from its Strava description."
  task backfill: :environment do
    today = Time.current.in_time_zone(Location.new.time_zone).to_date
    activities = Intervals.new.activities!(oldest: today - 30, newest: today).select do |activity|
      ActivityDescription::Generator.zwift?(activity) && activity[:strava_id].present?
    end

    activities.each { |activity| ZwiftRouteJob.perform_async(activity[:id]) }
    puts "Added #{activities.size} Zwift activities to the queue."
  end
end
