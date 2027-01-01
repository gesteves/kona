require "rails_helper"

RSpec.describe MastodonVersionJob do
  before do
    MastodonCredentials.store_client(instance: "mastodon.social", client_id: "a", client_secret: "b", redirect_uri: "c")
    MastodonCredentials.store_token(access_token: "token", handle: "@me@mastodon.social")
  end

  def answer(body) = allow(HTTParty).to receive(:get).with("https://mastodon.social/api/v2/instance", anything).and_return(body)

  it "keeps the API version of the instance, for the Social page" do
    expect(Mastodon.new.quote_policy?).to be_nil

    { { version: "4.5.0", api_versions: { mastodon: 7 } } => true,
      { version: "4.4.0", api_versions: { mastodon: 6 } } => false,
      { version: "4.2.0" } => false }.each do |body, supported|
      answer(http_response(body))
      described_class.new.perform
      expect(Mastodon.new.quote_policy?).to be(supported)
    end
  end

  it "raises when the instance does not answer, thus Sidekiq asks again" do
    answer(http_response("", success: false, code: 503))

    expect { described_class.new.perform }.to raise_error(ApplicationService::HttpError)
    expect(Mastodon.new.quote_policy?).to be_nil
  end

  it "asks nothing with no account" do
    MastodonCredentials.clear
    expect(HTTParty).not_to receive(:get)

    described_class.new.perform
  end
end
