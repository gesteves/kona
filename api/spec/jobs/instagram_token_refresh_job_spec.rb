require "rails_helper"

# threads_token_refresh_job_spec.rb covers the rules of the parent.
RSpec.describe InstagramTokenRefreshJob do
  it "renews the token of Instagram, and does not raise when that fails" do
    allow(Threads).to receive(:new)
    allow_any_instance_of(Instagram).to receive(:refresh!).and_return(:failed)
    allow(Rails.logger).to receive(:warn)

    expect { described_class.new.perform }.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with(/Instagram token refresh failed/)
    expect(Threads).not_to have_received(:new)
  end
end
