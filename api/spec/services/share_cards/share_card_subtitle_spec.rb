require "rails_helper"

RSpec.describe ShareCardSubtitle do
  def build(location: nil, **activity) = described_class.build(activity, location: location)

  it "gives the sport and the location of an outdoor activity" do
    expect(build(type: "Run", trainer: false, device_name: "Garmin Forerunner 970", location: "Portland, Oregon")).to eq("Run · Portland, Oregon")
    expect(build(type: "OpenWaterSwim", location: "San Francisco, California")).to eq("Swim · San Francisco, California")
    expect(build(type: "Ride")).to eq("Ride")
  end

  it "never says that a swim is indoor" do
    expect(build(type: "Swim", trainer: true, oauth_client_name: "FORM", device_name: "FORM Swim Goggles")).to eq("Swim")
  end

  it "gives the app and the location of an indoor activity" do
    expect(build(type: "VirtualRun", source: "ZWIFT", trainer: false, location: "Chili Pepper in Watopia")).to eq("Indoor Run · Zwift · Chili Pepper in Watopia")
    expect(build(type: "VirtualRide", oauth_client_name: "ROUVY", location: "Innsbruck, Austria")).to eq("Indoor Ride · Rouvy · Innsbruck, Austria")
    expect(build(type: "Ride", trainer: true, device_name: "PELOTON HOME_BIKE_V1")).to eq("Indoor Ride · Peloton")
    expect(build(type: "Ride", trainer: true, oauth_client_name: "Wahoo SYSTM")).to eq("Indoor Ride · Wahoo SYSTM")
  end

  it "gives no app when it is not known" do
    expect(build(type: "Ride", trainer: true, source: "GARMIN_CONNECT", device_name: "Garmin Edge 1050")).to eq("Indoor Ride")
    expect(build(type: "Rowing", trainer: true, source: "CONCEPT2", device_name: "CONCEPT2")).to eq("Indoor Row")
  end

  it "gives only the location of a sport that is not known" do
    expect(build(type: "Transition", location: "Boise, Idaho")).to eq("Boise, Idaho")
    expect(build(type: nil)).to eq("")
  end
end
