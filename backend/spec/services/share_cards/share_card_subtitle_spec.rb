require "rails_helper"

RSpec.describe ShareCardSubtitle do
  def build(location: nil, **activity) = described_class.build(activity, location: location)

  it "gives the sport and the location of an outdoor activity" do
    expect(build(type: "Run", trainer: false, device_name: "Garmin Forerunner 970", location: "Portland, Oregon")).to eq("Run · Portland, Oregon")
    expect(build(type: "OpenWaterSwim", location: "San Francisco, California")).to eq("Open water swim · San Francisco, California")
    expect(build(type: "Ride")).to eq("Ride")
  end

  it "never says that a swim is indoor" do
    expect(build(type: "Swim", trainer: true, oauth_client_name: "FORM", device_name: "FORM Swim Goggles")).to eq("Pool swim")
  end

  it "gives the length of the pool, in its own unit" do
    { 22.86 => "25 yd", 22.9 => "25 yd", 45.72 => "50 yd", 25.0 => "25 m", 50 => "50 m" }.each do |meters, length|
      expect(build(type: "Swim", pool_length: meters)).to eq("Pool swim · #{length}")
    end
    expect(build(type: "Swim", pool_length: 25.0, location: "Jackson, Wyoming")).to eq("Pool swim · 25 m · Jackson, Wyoming")
  end

  it "says that a swim with no pool is in open water" do
    expect(build(type: "Swim", trainer: false, location: "Richland, Washington")).to eq("Open water swim · Richland, Washington")
  end

  it "gives no length for an Endless Pool" do
    expect(build(type: "Swim", pool_length: 0.0)).to eq("Pool swim")
  end

  it "gives the app and the location of an indoor activity" do
    expect(build(type: "VirtualRun", source: "ZWIFT", trainer: false, location: "Chili Pepper in Watopia")).to eq("Indoor run · Zwift · Chili Pepper in Watopia")
    expect(build(type: "VirtualRide", oauth_client_name: "ROUVY", location: "Innsbruck, Austria")).to eq("Indoor ride · Rouvy · Innsbruck, Austria")
    expect(build(type: "Ride", trainer: true, device_name: "PELOTON HOME_BIKE_V1")).to eq("Indoor ride · Peloton")
    expect(build(type: "Ride", trainer: true, oauth_client_name: "Wahoo SYSTM")).to eq("Indoor ride · Wahoo SYSTM")
  end

  it "gives no app when it is not known" do
    expect(build(type: "Ride", trainer: true, source: "GARMIN_CONNECT", device_name: "Garmin Edge 1050")).to eq("Indoor ride")
    expect(build(type: "Rowing", trainer: true, source: "CONCEPT2", device_name: "CONCEPT2")).to eq("Indoor row")
  end

  it "gives only the location of a sport that is not known" do
    expect(build(type: "Transition", location: "Boise, Idaho")).to eq("Boise, Idaho")
    expect(build(type: nil)).to eq("")
  end
end
