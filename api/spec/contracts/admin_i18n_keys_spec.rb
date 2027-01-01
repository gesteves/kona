require "rails_helper"

# The admin JavaScript reads its words from a `data-admin-i18n` table (refer to AdminHelper#
# admin_i18n_data and app/javascript/lib/i18n.js). `t` in that file gives an empty string for a key
# that the table does not hold, with no message, and no spec renders those words. This spec finds
# each key in the source and checks that the locale file holds it below the scope of its view.
RSpec.describe "Admin JavaScript i18n keys" do
  # The scope that each view gives to the controller of a file, by its path below app/javascript. The location view also gives
  # `state: "admin.location.state"`, thus the `state.*` keys of that file are below admin.location.
  # The two social views give `shared: "admin.js.shared"`, thus their `shared.*` keys are below
  # admin.js.
  SCOPES = {
    "controllers/card_choices_controller.js" => %w[admin.js.card_choices],
    "controllers/location_map_controller.js" => %w[admin.js.location admin.location],
    "controllers/social_controller.js" => %w[admin.js.social admin.js],
    "controllers/social_post_controller.js" => %w[admin.js.social_post admin.js],
    "controllers/social_story_controller.js" => %w[admin.js.social_story],
    "controllers/republish_controller.js" => %w[admin.js.republish],
    "controllers/media_upload_controller.js" => %w[admin.js.media_upload],
    # These two get the table of the social controller.
    "lib/mention_rows.js" => %w[admin.js.social],
    "lib/preview_panel.js" => %w[admin.js.social admin.js]
  }.freeze

  # These two get the table of the controller that makes them, thus each of their keys
  # must be below EACH of these scopes.
  SHARED = {
    "lib/picture_tiles.js" => %w[admin.js.social_post admin.js.social_story admin.js.media_upload],
    "lib/schedule_fields.js" => %w[admin.js.social admin.js.social_story]
  }.freeze

  # A key in `this.words("…")` or `t(this.words, "…")`. A key in a template literal names its
  # part at run time, and the spec reads the parts before the `${`.
  KEY_CALL = /(?:this\.words\(|t\(this\.words, )(?:"([^"]+)"|`([^`]+)`)/

  SCOPES.each do |file, scopes|
    it "names keys of #{file} that config/locales/en.yml holds" do
      source = Rails.root.join("app/javascript", file).read
      keys = source.scan(KEY_CALL).map { |plain, literal| plain || literal.split("${").first.chomp(".") }
      expect(keys).not_to be_empty, "#{file} reads no keys, thus this spec covers nothing."

      keys.uniq.each do |key|
        found = scopes.any? do |scope|
          I18n.exists?("#{scope}.#{key}") || I18n.t("#{scope}.#{key}", default: nil).is_a?(Hash)
        end
        expect(found).to be(true), "#{file} reads #{key.inspect}, which is below none of #{scopes.inspect} in en.yml."
      end
    end
  end

  SHARED.each do |file, scopes|
    it "names keys of #{file} that config/locales/en.yml holds for each controller that uses it" do
      source = Rails.root.join("app/javascript", file).read
      keys = source.scan(KEY_CALL).map { |plain, literal| plain || literal.split("${").first.chomp(".") }
      expect(keys).not_to be_empty, "#{file} reads no keys, thus this spec covers nothing."

      keys.uniq.product(scopes).each do |key, scope|
        expect(I18n.exists?("#{scope}.#{key}")).to be(true), "#{file} reads #{key.inspect}, which #{scope} does not hold in en.yml."
      end
    end
  end
end
