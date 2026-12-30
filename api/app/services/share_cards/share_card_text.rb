require "cgi"
require "vips"

# The type of the share cards: the fonts, the sizes, and the measure of a text. The sizes are the
# mobile type scale of the public site, from a 390px screen to 1080px.
module ShareCardText
  SANS = "IBM Plex Sans Condensed".freeze
  MONO = "IBM Plex Mono".freeze
  BODY = "Lato".freeze

  TITLE = 108
  TITLE_MIN = 66
  STAT = 66
  STAT_MIN = 48
  UNIT = 44
  SUBTITLE = 33
  LABEL = 28
  SITE = 22
  # The label of a stat on a photo. It is larger than LABEL, because the font is thin.
  STAT_LABEL = 36

  # The height of a capital letter, as a share of the font size.
  CAPITALS = { SANS => 0.698, MONO => 0.698, BODY => 0.717 }.freeze

  # The fonts that `.width` measures, as Pango names them.
  TITLE_FONT = "#{SANS} Bold".freeze
  UNIT_FONT = "#{SANS} Regular".freeze
  SUBTITLE_FONT = "#{BODY} Light".freeze
  LABEL_FONT = "#{MONO} Light".freeze

  module_function

  # @return [Integer] The height of the capitals of a font, in pixels.
  def capitals(size, family = SANS) = (size * CAPITALS.fetch(family)).round

  # @return [String] The text for an SVG. The fonts have no emoji, and an SVG has no control
  #   characters, thus both go away.
  def escape(text) = CGI.escapeHTML(clean(text))

  # @return [Integer] The width of a text, in pixels.
  def width(text, size, font)
    text = escape(text)
    text.empty? ? 0 : Vips::Image.text(text, font: "#{font} #{size}", dpi: 72).width
  end

  # The largest size that puts the title on one line, or two lines of the smallest size.
  # @return [Array(Integer, Array<String>)] The size and the lines.
  def fit_title(title, max)
    title = clean(title)
    size = TITLE.step(TITLE_MIN, -6).find { |candidate| width(title, candidate, TITLE_FONT) <= max }
    return [ size, [ title ] ] if size

    lines = title.split.each_with_object([]) do |word, all|
      longer = [ all.last, word ].compact.join(" ")
      all.any? && width(longer, TITLE_MIN, TITLE_FONT) <= max ? all[-1] = longer : all << word
    end
    lines = [ lines[0], lines[1..].join(" ") ].compact_blank if lines.size > 2
    [ TITLE_MIN, lines.map { |line| truncate(line, TITLE_MIN, TITLE_FONT, max) } ]
  end

  # @return [String] The text, or its start and an ellipsis when it is wider than `max`.
  def truncate(text, size, font, max)
    text = clean(text)
    return text if width(text, size, font) <= max

    longest = (0...text.length).bsearch { |length| width("#{text[0..length]}…", size, font) > max } || text.length
    # It cuts between two words when there is a space, and never in a word of a longer text.
    cut = text[0...longest]
    cut = cut[/\A.*(?=\s)/] || cut unless text[longest] == " "
    "#{cut.rstrip}…"
  end

  def clean(text) = text.to_s.gsub(/[\p{Extended_Pictographic}\u{FE0F}\u{200D}[:cntrl:]&&[^©®™]]/, " ").squish

  private_class_method :clean
end
