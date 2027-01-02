module WorkoutsHelper
  # Tells if today has a workout.
  #
  # ⚠️ Nil and an empty list are different. Nil means that no TrainerRoad calendar is connected, and
  # the widgets then assume a workout. An empty list is a rest day.
  # @param workouts [Array<Hash>, nil] The result of Widgets::BaseController#planned_workouts.
  def workout_scheduled?(workouts)
    workouts.nil? || workouts.any?
  end

  # Tells if today is a rest day, that is, a day with no workout.
  def rest_day?(workouts)
    !workout_scheduled?(workouts)
  end
end
