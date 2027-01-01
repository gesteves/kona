require "rails_helper"

RSpec.describe ConnectedAppPresenter do
  subject(:app) { described_class.new(**attrs) }

  let(:attrs) do
    {
      key: :whoop,
      name: "Whoop",
      description: "Adds strain to your activity descriptions.",
      connected: true,
      connect_path: "/whoop/auth",
      disconnect_path: "/connected-apps/whoop"
    }
  end

  # ⚠️ There is no :unconfigured state. An integration whose credentials are absent gets no card
  # at all, and Admin::ConnectedAppsController is what leaves it off the page.
  # spec/requests/admin/connected_apps_spec.rb covers that.
  context "when nothing is attached" do
    let(:attrs) { super().merge(connected: false) }

    it "offers connect only" do
      expect(app.state).to eq(:disconnected)
      expect(app).not_to be_disconnectable
    end
  end

  context "when attached and healthy" do
    it "offers disconnect only" do
      expect(app.state).to eq(:connected)
      expect(app).to be_disconnectable
    end
  end

  # This is the state that the error path exists for: the tokens are still in Redis, thus the code
  # cannot know it from :connected without the error value.
  context "when attached but the service has rejected the credentials" do
    let(:attrs) { super().merge(error: "Whoop rejected the last token refresh (HTTP 401).") }

    it "reports it as needing attention" do
      expect(app.state).to eq(:error)
    end

    it "keeps disconnect, because the credentials are still there" do
      expect(app).to be_disconnectable
    end
  end

  # Bluesky uses this presenter and gives no error, thus a blank value must not become :error.
  # A DOM id must never come from a translated word, thus it comes from the path.
  it "names its confirmation dialog from the disconnect path" do
    expect(app.disconnect_dialog_id).to eq("disconnect-connected-apps-whoop")
  end

  it "ignores a blank error" do
    expect(described_class.new(**attrs.merge(error: "")).state).to eq(:connected)
  end

  it "shows initials for an app with no icon" do
    expect(app).to have_attributes(icon: nil, initials: "W")
    expect(described_class.new(**attrs, key: :strava)).to have_attributes(icon: "strava", initials: nil)
  end

  it "knows the apps that connect with a form" do
    expect(app).not_to be_form
    expect(described_class.new(**attrs, key: :trainer_road)).to have_attributes(form?: true, form_id: "connect-trainer-road")
  end
end
