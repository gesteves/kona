require "rails_helper"

RSpec.describe "Whoop", type: :request do
  let(:stats) do
    {
      physiological_cycle: { id: 100, score: { strain: 12.3458 } },
      sleep: { id: 200, end: "2026-05-30T13:00:00.000Z", score: { sleep_performance_percentage: 92.4 } },
      recovery: { score: { recovery_score: 55.6 } }
    }
  end

  before do
    # Do not use Redis or Google Maps for the timezone. Use the default value.
    allow(Location).to receive(:new).and_return(instance_double(Location, latitude: nil, longitude: nil))
    allow_any_instance_of(TrainerRoad).to receive(:workouts).and_return([])
    allow_any_instance_of(Intervals).to receive(:scheduled_workouts).and_return([])
    allow_any_instance_of(Whoop).to receive(:stats).and_return(stats)
    allow_any_instance_of(FontAwesome).to receive(:svg).and_return('<svg class="stub-icon"></svg>')
  end

  it_behaves_like "a live-update fragment", "/widgets/whoop"

  it "renders the referral link with the hidden new-tab hint as markup" do
    stub_env("WHOOP_REFERRAL_URL" => "https://join.example.com/whoop")

    get "/widgets/whoop", headers: auth_headers

    expect(response.body).to include('Whoop<span class="sr-only"> (opens in a new tab)</span></a>')
    expect(response.body).to include('get one month free<span class="sr-only"> (opens in a new tab)</span></a>')
  end

  it "renders the Whoop markup" do
    get "/widgets/whoop", headers: auth_headers

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("stats__heading")
    expect(response.body).to include("Whoop")
    expect(response.body).to include("Sleep")
    expect(response.body).to include("92")        # sleep score, rounded
    expect(response.body).to include("Recovery")
    expect(response.body).to include("56")        # recovery score, rounded
    expect(response.body).to include("Strain")
    expect(response.body).to include("12.3")      # strain score, one decimal
    expect(response.body).to include("<svg")      # icon markup is rendered unescaped
  end

  it "sets the caching headers" do
    get "/widgets/whoop", headers: auth_headers

    cache_control = response.headers["Cache-Control"]
    expect(cache_control).to include("public")
    expect(cache_control).to include("max-age=0")
    expect(cache_control).to include("stale-while-revalidate=300")

    edge = response.headers["CDN-Cache-Control"]
    expect(edge).to include("public")
    expect(edge).to include("max-age=300")
    expect(edge).to include("stale-while-revalidate=3600")
    expect(edge).to include("stale-if-error=86400")
  end

  it "embeds a relative same-origin refetch URL" do
    get "/widgets/whoop", headers: auth_headers

    expect(response.body).to include('data-live-update-url-value="/widgets/whoop"')
  end

  describe "the label of a low strain" do
    before { stats[:physiological_cycle][:score][:strain] = 5.0 }

    it "is a rest day when neither calendar has a workout" do
      get "/widgets/whoop", headers: auth_headers

      expect(response.body).to include("Rest Day")
    end

    it "is not a rest day when only Intervals.icu has a workout today" do
      today = Time.current.in_time_zone(TimeZoneResolver.default).to_date
      allow_any_instance_of(Intervals).to receive(:scheduled_workouts).with(today).and_return([ { name: "Long Run", type: "Run" } ])

      get "/widgets/whoop", headers: auth_headers

      expect(response.body).to include("Light")
      expect(response.body).not_to include("Rest Day")
    end

    it "is not a rest day when TrainerRoad fails and Intervals.icu has a workout" do
      allow_any_instance_of(TrainerRoad).to receive(:workouts).and_raise("feed down")
      allow_any_instance_of(Intervals).to receive(:scheduled_workouts).and_return([ { name: "Long Run", type: "Run" } ])

      get "/widgets/whoop", headers: auth_headers

      expect(response.body).not_to include("Rest Day")
    end

    it "is a rest day when TrainerRoad has no workout and Intervals.icu fails" do
      allow_any_instance_of(Intervals).to receive(:scheduled_workouts).and_raise("down")

      get "/widgets/whoop", headers: auth_headers

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Rest Day")
    end

    it "is not a rest day when no calendar is connected" do
      allow_any_instance_of(TrainerRoad).to receive(:workouts).and_return(nil)

      get "/widgets/whoop", headers: auth_headers

      expect(response.body).to include("Light")
      expect(response.body).not_to include("Rest Day")
    end

    it "is a rest day when TrainerRoad fails and Intervals.icu has no workout" do
      allow_any_instance_of(TrainerRoad).to receive(:workouts).and_raise("feed down")

      get "/widgets/whoop", headers: auth_headers

      expect(response.body).to include("Rest Day")
    end
  end

  context "when the stats are unavailable" do
    before { allow_any_instance_of(Whoop).to receive(:stats).and_return(nil) }

    it "returns an empty body so the live-update controller collapses the placeholder" do
      get "/widgets/whoop", headers: auth_headers

      expect(response).to have_http_status(:ok)
      expect(response.body.strip).to be_empty
    end
  end

  it "requires the API_TOKEN bearer (the proxy injects it; direct hits are rejected)" do
    get "/widgets/whoop"
    expect(response).to have_http_status(:unauthorized)

    get "/widgets/whoop", headers: { "Authorization" => "Bearer wrong" }
    expect(response).to have_http_status(:unauthorized)
  end
end
