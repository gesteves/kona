require "rails_helper"

# ⚠️ A job from before a deploy can be in the queue. With no class, Sidekiq would retry it for 24 hours.
RSpec.describe "The jobs of the old Course maps page" do
  it "end with no error for the arguments that the queue can hold" do
    expect { MapTilesetJob.new.perform("track") }.not_to raise_error
    expect { RaceTrackJob.new.perform("i1", "Race – Bike", "Cycling") }.not_to raise_error
  end
end
