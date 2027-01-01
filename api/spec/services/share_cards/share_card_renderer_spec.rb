require "rails_helper"

RSpec.describe ShareCardRenderer do
  let(:svgs) { [] }

  before do
    stub_env("SITE_URL" => "https://www.blog.test")
    allow(ShareCardMap).to receive(:build) do |frame:, route:, **|
      image = Vips::Image.black(frame.image_width, frame.image_height, bands: 3).copy(interpretation: :srgb)
      ShareCardMap::Result.new(image: image, points: route.map { |_, _, meters| [ 100 + meters / 100, 100.0 ] }, credit: "© Zwift")
    end
    allow(Vips::Image).to receive(:svgload_buffer).and_wrap_original { |original, svg| svgs << svg; original.call(svg) }
  end

  def render(changes = {}, settings = {}, format: "story")
    data = share_card_data(changes)
    png = described_class.new(data: data, settings: ShareCardSettings.new(data, settings), format: format).render
    Vips::Image.new_from_buffer(png, "")
  end

  # @return [Array<String>] Each text of the last card.
  def texts = Nokogiri::XML(svgs.last).css("text").map(&:text)

  it "renders each format at its size" do
    expect(render.size).to eq([ 1080, 1920 ])
    expect(render(format: "post").size).to eq([ 1080, 1350 ])
    expect(render(format: "square").size).to eq([ 1080, 1080 ])
    expect(render(format: "wide").size).to eq([ 2160, 1080 ])
  end

  it "has no map on the square format" do
    data = share_card_data
    card = described_class.new(data: data, settings: ShareCardSettings.new(data), format: "square")
    card.render

    expect(texts).to include("Boarstone +1", "2:00:48", "POWER (W)", "BLOG.TEST")
    expect(card.render_map).to be_nil
    expect(ShareCardMap).not_to have_received(:build)
  end

  describe "the wide format" do
    # @return [Array<Integer>] The horizontal position of each text at the left of its column.
    def lefts = Nokogiri::XML(svgs.last).css("text:not([text-anchor])").map { |text| text["x"].to_i }

    it "has a square map, also with no chart" do
      [ {}, { "charts" => [] } ].each { |settings| render({}, settings, format: "wide") }

      expect(ShareCardMap).to have_received(:build).with(hash_including(frame: having_attributes(width: 1080, height: 1080))).twice
      expect(texts).to include("© Zwift")
    end

    # ⚠️ The labels of the map go on at the end, thus they need the same position as the map.
    it "puts the map, its route, and its labels at the right of the text" do
      allow(ShareCardMap).to receive(:build) do |frame:, **|
        map = ->(*color) { (Vips::Image.black(frame.width, frame.height, bands: 3) + color).cast(:uchar).copy(interpretation: :srgb) }
        ShareCardMap::Result.new(image: map.call(0, 0, 200), points: [ [ 100.0, 500.0 ], [ 900.0, 500.0 ] ], credit: nil, labels: [ map.call(0, 90, 0), map.call(0, 90, 0) ])
      end
      card = render(format: "wide")

      expect([ card.getpoint(5, 5), card.getpoint(1085, 5), card.getpoint(2155, 1075) ]).to eq([ [ 255, 255, 255 ], [ 0, 90, 0 ], [ 0, 90, 0 ] ])
      expect(svgs.last).to include('<g transform="translate(1080 0)"><clipPath id="map">')
      expect(lefts.min).to be_between(60, 72)
      expect(Nokogiri::XML(svgs.last).css("text").find { |text| text.text == "BLOG.TEST" }["x"]).to eq("1008")
    end

    it "gives the full width to the text when there is no map" do
      expect(render({ "route" => [] }, {}, format: "wide").size).to eq([ 2160, 1080 ])
      expect(lefts.min).to be_between(60, 72)
    end
  end

  it "shows the texts, the stats, and the domain of the site" do
    render

    expect(texts).to include("SATURDAY, DECEMBER 26, 2026 · 10:00 AM", "Boarstone +1", "Tempus Fugit in Watopia", "2:00:48", "212W", "IF", "TSS",
                             "POWER (W)", "HEART RATE (BPM)", "© Zwift", "BLOG.TEST")
  end

  it "puts the center of the domain at the center of the logo" do
    card = render
    logo, domain = [ [ 0, 540 ], [ 540, 540 ] ].map do |left, width|
      _, top, _, height = card.crop(left, 1760, width, 160).find_trim(background: [ 255, 255, 255 ], threshold: 40)
      top + height / 2.0
    end

    expect(domain).to be_within(1.5).of(logo)
  end

  it "keeps the map at one height, with a long title and with a short one" do
    render
    render({ "title" => "Ironman 70.3 World Championship course recon with friends" })

    expect(ShareCardMap).to have_received(:build).with(hash_including(frame: having_attributes(height: 828))).twice
  end

  it "gives the space of the charts to the map when both are off" do
    render({}, { "charts" => [] })

    expect(ShareCardMap).to have_received(:build).with(hash_including(frame: having_attributes(height: be > 828)))
    expect(texts).not_to include("POWER (W)")
  end

  describe "a card with no chart" do
    # @return [Array<Integer>] The font size of the title and of the first stat.
    def sizes = Nokogiri::XML(svgs.last).css("text.heading").to_a.values_at(0, -1).map { |text| text["font-size"].to_i }

    # @return [Array<Integer>] The vertical position of each value of the stats.
    def rows = Nokogiri::XML(svgs.last).css("text.heading").to_a.last(4).map { |text| text["y"].to_i }.uniq

    it "makes the title and the stats larger, when no map above the text takes the space" do
      render({}, { "charts" => [] }, format: "square")
      expect(sizes[0]).to be > ShareCardText::TITLE
      expect(sizes[1]).to be > ShareCardText::STAT
      expect(rows.size).to eq(2)

      render({}, { "charts" => [] }, format: "story")
      expect(sizes[0]).to be <= ShareCardText::TITLE
      expect(sizes[1]).to be <= ShareCardText::STAT
    end

    it "has the stats in one row when the card is wide" do
      render({}, { "charts" => [], "show_map" => "0" }, format: "wide")
      expect(rows.size).to eq(1)
    end

    it "keeps each text above the logo and in its order, with a long title and with no stat" do
      [ { "title" => "Ride" }, { "title" => "A long ride with a name " * 8 }, { "title" => "x" * 200 }, { "stats" => [] } ].each do |settings|
        render({}, { "charts" => [], **settings }, format: "square")
        positions = Nokogiri::XML(svgs.last).css("text").map { |text| text["y"].to_i }
        expect(positions[0...-1].max).to be < 1080 - 72 - 66
        expect(positions[0...3]).to eq(positions[0...3].sort)
      end
    end
  end

  it "draws the charts in the order of the owner" do
    kinds = []
    allow(ShareCardChart).to receive(:new).and_wrap_original { |original, chart, **options| kinds << chart["kind"]; original.call(chart, **options) }
    render({}, { "charts" => %w[heart_rate power] })

    expect(kinds.uniq).to eq(%w[heart_rate power])
  end

  it "shows only the stats and the charts that the owner selected" do
    render({}, { "stats" => %w[distance], "charts" => %w[heart_rate] })

    expect(texts).to include("72.4km", "HEART RATE (BPM)")
    expect(texts).not_to include("TIME", "POWER (W)")
    expect(render({}, { "stats" => [], "charts" => [] }).size).to eq([ 1080, 1920 ])
  end

  it "makes four wide stats smaller, thus none is on another" do
    stats = { "time" => [ "12:00:48", nil ], "distance" => [ "272.4", "km" ], "climbing" => [ "12,402", "m" ], "calories" => [ "11,563", "kcal" ] }
    render({ "stats" => stats }, { "stats" => stats.keys })

    sizes = Nokogiri::XML(svgs.last).css("text.heading").map { |text| text["font-size"].to_i }.last(4)
    expect(sizes.uniq).to match([ be_between(48, 65) ])
  end

  # ⚠️ After a zoom, a part of the route is outside the map, and it would go across the text.
  it "clips the route to the map" do
    render

    expect(svgs.last).to include('<clipPath id="map"><rect width="1080" height="828"/></clipPath><g clip-path="url(#map)"><polyline')
  end

  it "gives the map of each format its own position" do
    settings = { "story_x" => 40, "post_zoom" => 1 }
    render({}, settings)
    render({}, settings, format: "post")

    expect(ShareCardMap).to have_received(:build).with(hash_including(frame: having_attributes(height: 828, x: 40.0, zoom: 0.0)))
    expect(ShareCardMap).to have_received(:build).with(hash_including(frame: having_attributes(height: 300, x: 0.0, zoom: 1.0)))
  end

  # ⚠️ The page gets the height of the map from this size, and Mapbox gives 2560px at the most.
  it "gives the map only, with the bleed" do
    map = lambda do |changes, settings|
      data = share_card_data(changes)
      described_class.new(data: data, settings: ShareCardSettings.new(data, settings), format: "story").render_map
    end

    expect(Vips::Image.new_from_buffer(map.call({}, {}), "").size).to eq([ 2160, 1828 ])
    expect(Vips::Image.new_from_buffer(map.call({ "subtitle" => "" }, { "stats" => [], "charts" => [] }), "").height).to be <= 2560
    expect(map.call({ "route" => [] }, {})).to be_nil
  end

  # ⚠️ This is the privacy control.
  it "gives the map no hidden part, and draws the two dots at the ends of the part that shows" do
    render({}, { "hide_first" => 2500, "hide_last" => 1500 })

    expect(ShareCardMap).to have_received(:build) { |route:, **| expect(route.map(&:last)).to all(be_between(2500, 8500)) }
    centers = Nokogiri::XML(svgs.last).css("circle").map { |circle| circle["cx"].to_f }.uniq
    expect(centers).to eq([ 125.0, 185.0 ])
  end

  it "measures the hidden part in feet for an athlete with imperial units" do
    render({ "unit" => "imperial" }, { "hide_first" => 1000 })

    expect(ShareCardMap).to have_received(:build) { |route:, **| expect(route.first.last).to be_within(0.1).of(304.8) }
  end

  it "renders a card with no map when all of the route is hidden, and when there is no GPS data" do
    expect(render({}, { "hide_first" => 100_000 }).size).to eq([ 1080, 1920 ])
    expect(render({ "route" => [], "world" => nil }).size).to eq([ 1080, 1920 ])
    expect(ShareCardMap).not_to have_received(:build)
  end

  it "renders an activity with almost no data" do
    empty = { "stats" => { "time" => [ "5:00", nil ] }, "charts" => [], "route" => [], "subtitle" => "", "date" => nil, "start_time" => nil, "duration" => 0 }

    expect(render(empty, format: "post").size).to eq([ 1080, 1350 ])
    expect(render(empty.merge("stats" => {})).size).to eq([ 1080, 1920 ])
  end

  # ⚠️ The title comes from a form, and an SVG that is not correct gives no card.
  it "escapes the text, and removes the emoji that the fonts do not have" do
    render({}, { "title" => %(Fun <b>& "games" 🏃 today) })

    expect(texts).to include(%(Fun <b>& "games" today))
  end

  # ⚠️ The logo of the card is the logo of the admin header, with its color replaced.
  it "draws the logo in black" do
    render

    expect(svgs.last).to include('fill="#000000"')
    expect(svgs.last).not_to include("#020a0a")
  end

  it "uses the colors of the site in the dark mode, and keeps the marks of the map" do
    light = render
    light_dots = Nokogiri::XML(svgs.last).css("circle").map { |circle| circle["fill"] }
    dark = render({}, { "style" => "dark" })

    expect([ light, dark ].map { |card| card.getpoint(5, 1910) }).to eq([ [ 255, 255, 255 ], [ 0, 0, 0 ] ])
    expect(svgs.last).to include('stop-color="#EEF5FC"', "fill: #ADADAD", 'stroke="#CBE2F6"', 'stroke="#BF0222"')
    ShareCardTheme::LIGHT.to_h.slice(:text, :secondary).each_value { |color| expect(svgs.last).not_to include(%(fill="#{color}")) }
    expect(Nokogiri::XML(svgs.last).css("circle").map { |circle| circle["fill"] }).to eq(light_dots)
  end

  describe "the stats format" do
    # @return [Vips::Image]
    def render_stats(stats, changes = {}, style: "light") = render(changes, { "format" => "stats", "style" => style, "stats" => stats }, format: "stats")

    it "shows the logo and each selected stat, on a transparent card" do
      card = render_stats(%w[time distance climbing power load])

      expect(texts).to eq([ "TIME", "2:00:48", "DISTANCE", "72.4 km", "CLIMBING", "402 m", "AVG POWER", "212 W", "TSS", "116" ])
      expect([ card.size, card.bands, card.getpoint(5, 5).last ]).to eq([ [ 1080, 1920 ], 4, 0 ])
      expect(card.extract_band(3).max).to eq(255)
      expect(ShareCardMap).not_to have_received(:build)
    end

    it "has white text in the light style, and black text in the dark style" do
      colors = %w[light dark].map do |style|
        card = render_stats(%w[time], style: style)
        card.extract_band(0, n: 3).avg.zero? ? "black" : svgs.last.scan(/#\h{6}/).uniq
      end
      expect(colors).to eq([ %w[#FFFFFF], "black" ])
    end

    it "makes many stats smaller, thus they stay between the controls of Instagram" do
      stats = ShareCardStats::KEYS.index_with { [ "1:23", nil ] }
      card = render_stats(stats.keys, { "stats" => stats })
      _, top, _, height = card.extract_band(3).find_trim(background: [ 0 ])

      expect(top).to be_between(249, 260)
      expect(top + height).to be <= 1671
    end

    it "shows the logo with no stat, and has no map to move" do
      { "stats" => [ 1080, 1920 ], "stats_row" => [ 1920, 1080 ] }.each do |format, size|
        data = share_card_data
        card = described_class.new(data: data, settings: ShareCardSettings.new(data, "format" => format, "stats" => []), format: format)

        expect(Vips::Image.new_from_buffer(card.render, "").size).to eq(size)
        expect(card.render_map).to be_nil
      end
    end

    it "puts the stats in one row in the horizontal format, in the card also when there are many" do
      all = ShareCardStats::KEYS.index_with { [ "12:34:56", nil ] }
      [ %w[time distance climbing power], ShareCardStats::KEYS ].each do |keys|
        card = render({ "stats" => all }, { "format" => "stats_row", "stats" => keys }, format: "stats_row")
        values = Nokogiri::XML(svgs.last).css("text.heading")
        left, _, width, = card.extract_band(3).find_trim(background: [ 0 ])

        expect(values.map { |text| text["y"] }.uniq.size).to eq(1)
        expect(values.map { |text| text["x"].to_i }.each_cons(2)).to all(satisfy { |a, b| a < b })
        expect(left).to be >= 70
        expect(left + width / 2).to be_within(6).of(960)
      end
    end
  end

  # ⚠️ The site and the cards must not have different colors.
  it "has only colors of the site" do
    site = Rails.root.join("../web/source/stylesheets/base/_props.scss").read.scan(/#\h{6}\b|#\h{3}\b/).map(&:upcase) + %w[#FFFFFF #000000 #666666]
    colors = [ ShareCardTheme::LIGHT, ShareCardTheme::DARK ].flat_map { |theme| theme.to_h.except(:fill).values.flatten }
    expect(colors - site).to be_empty
  end

  describe ShareCardText do
    it "makes a long title smaller, then puts it on two lines, then cuts it" do
      expect(described_class.fit_title("Boarstone +1", 936)).to eq([ 108, [ "Boarstone +1" ] ])
      expect(described_class.fit_title("Escape from Alcatraz – Swim", 936)).to match([ be_between(66, 107), [ "Escape from Alcatraz – Swim" ] ])

      size, lines = described_class.fit_title("Ironman 70.3 World Championship course recon with some very good friends", 936)
      expect([ size, lines.size ]).to eq([ 66, 2 ])
      expect(lines.last).to end_with("…")
      expect(lines.map { |line| described_class.width(line, 66, described_class::TITLE_FONT) }).to all(be <= 936)
    end

    it "cuts a long subtitle between two words" do
      cut = described_class.truncate("2 hours of endurance " * 8, 33, described_class::SUBTITLE_FONT, 936)

      expect(cut).to match(/ (?:2|hours|of|endurance)…\z/)
      expect(described_class.width(cut, 33, described_class::SUBTITLE_FONT)).to be <= 936
    end

    it "cuts one very long word" do
      expect(described_class.fit_title("a" * 200, 936).last).to match([ /\Aa+…\z/ ])
    end

    it "gives no width for an empty text" do
      expect(described_class.width("🏃", 33, described_class::SUBTITLE_FONT)).to eq(0)
    end
  end
end
