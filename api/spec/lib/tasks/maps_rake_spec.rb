require "rails_helper"
require "rake"

RSpec.describe "maps:tracks" do
  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("maps:tracks") }

  before do
    stub_env("MAPBOX_USERNAME" => "owner", "MAPBOX_SECRET_TOKEN" => "sk.secret", "CONFIRM_DELETE" => nil)
    $redis.hset("maps:tracks", "run_a", { title: "Run course", status: "ready", tileset_id: "owner.run_a", uploaded_at: "2026-08-01" }.to_json)
    $redis.hset("maps:tracks", "bike_b", { title: "Bike course", status: "failed", uploaded_at: "2026-09-01" }.to_json)
    allow(HTTParty).to receive(:delete).and_return(instance_double(HTTParty::Response, success?: true, code: 204))
  end

  def run
    task = Rake::Task["maps:tracks"]
    task.reenable
    task.invoke
  end

  it "lists each track with its tileset and its source, and deletes nothing" do
    expect { run }.to output(%r{2 track.*Run course.*owner\.run_a.*tileset-source/owner/run_a.*Bike course.*owner\.bike_b}m).to_stdout
    stub_env("MAPBOX_USERNAME" => "owner", "MAPBOX_SECRET_TOKEN" => "sk.secret", "CONFIRM_DELETE" => "1")
    expect { run }.to output(/Nothing was deleted/).to_stdout

    expect(HTTParty).not_to have_received(:delete)
    expect($redis.hgetall("maps:tracks").size).to eq(2)
  end

  context "with the flag" do
    before { stub_env("MAPBOX_USERNAME" => "owner", "MAPBOX_SECRET_TOKEN" => "sk.secret", "CONFIRM_DELETE" => "yes") }

    it "deletes the tileset, the source, and the record" do
      expect { run }.to output(/Deleted run_a/).to_stdout

      %w[owner.run_a sources/owner/run_a owner.bike_b sources/owner/bike_b].each do |path|
        expect(HTTParty).to have_received(:delete).with("https://api.mapbox.com/tilesets/v1/#{path}", hash_including(query: { access_token: "sk.secret" }))
      end
      expect($redis.hgetall("maps:tracks")).to be_empty
    end

    it "keeps the record of a track that Mapbox did not delete, and does not print the token" do
      allow(HTTParty).to receive(:delete).with(/run_a/, anything).and_raise("no answer from ?access_token=sk.secret")

      expect { expect { run }.to raise_error(SystemExit).and output(/1 track/).to_stderr }.to output(satisfy { |text| text.include?("Could not delete run_a") && text.exclude?("sk.secret") }).to_stdout
      expect($redis.hgetall("maps:tracks").keys).to eq([ "run_a" ])
    end
  end
end
