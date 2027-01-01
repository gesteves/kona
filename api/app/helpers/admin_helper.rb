module AdminHelper
  # The groups of the admin nav, in order. The first group has no :key, thus it has no caption.
  #
  # This is data, thus the code for `data-drawer="close"`, for the current page, and for the icons is
  # in layouts/_admin_nav_item.html.erb, one time only.
  #
  # ⚠️ :key gives the DOM id of the caption, and the label does not. The label is a translation,
  # thus an id from it would change with a word, and `aria-labelledby` points at that id.
  # @param nav [AdminNavPresenter] The state that the nav shows.
  # @return [Array<Hash>] Each group has :items, and a group with a caption has :key and :label. Each
  #   item has :label, :path, and :icon, which holds the three arguments of icon_svg. An item can
  #   also have :tab, the short label of an item that is in the tab bar of a phone. It can have
  #   :note, a quiet text, and :badge, a hash of :count and the hidden :label that says what the count is.
  def admin_nav_groups(nav)
    [
      { items: [
        { label: t("admin.pages.home"), tab: t("admin.pages.home"), path: root_path, icon: %w[classic light house] }
      ] },
      { key: "make", label: t("admin.nav.groups.make"), items: [
        { label: t("admin.pages.social"), tab: t("admin.pages.social"), path: social_path, icon: %w[classic light paper-plane] },
        { label: t("admin.pages.share_cards"), tab: t("admin.nav.tabs.share_cards"), path: share_cards_path, icon: %w[classic light wave-pulse] },
        { label: t("admin.pages.course_maps"), path: course_maps_path, icon: %w[classic light route] },
        { label: t("admin.pages.contentful_uploads"), path: contentful_uploads_path, icon: %w[classic light images] }
      ] },
      { key: "site", label: t("admin.nav.groups.site"), items: [
        { label: t("admin.pages.location"), path: location_path, icon: %w[classic light location-dot], note: nav.place },
        { label: t("admin.pages.spam"), path: spam_path, icon: %w[classic light inbox],
          badge: admin_nav_badge(nav.quarantine_count, "waiting") },
        { label: t("admin.pages.connected_apps"), path: connected_apps_path, icon: %w[classic light plug],
          badge: admin_nav_badge(nav.apps_needing_attention, "attention") }
      ] }
    ]
  end

  # @param groups [Array<Hash>] The groups from #admin_nav_groups.
  # @return [Array<Hash>] The items of the tab bar of a phone. Each other item is in the More sheet.
  def admin_tab_items(groups)
    groups.flat_map { |group| group[:items] }.select { |item| item[:tab] }
  end

  # Tells if the current page is one that a phone shows in the More sheet only.
  # @param groups [Array<Hash>] The groups from #admin_nav_groups.
  # @return [Boolean]
  def admin_more_current?(groups)
    groups.flat_map { |group| group[:items] }.any? { |item| !item[:tab] && admin_nav_current(item[:path]) }
  end

  # The words that a Stimulus controller renders, as JSON for a `data-admin-i18n` attribute.
  #
  # ⚠️ JavaScript cannot read config/locales/en.yml. Thus the server reads the locale file and the
  # browser reads this attribute, through app/javascript/lib/i18n.js.
  #
  # It is a plain `data-` attribute, which a controller parses one time at `connect()`. It is not
  # a Stimulus value, which the controller would parse again at each read.
  #
  # @param scope [String] The translation scope of the words of that controller. A scope with no
  #   key of its own gives the nested scopes alone.
  # @param nested [Hash{Symbol=>String}] A name, and one more scope to put below it. For example,
  #   the Location page carries `admin.location.state`, which the presenter also reads.
  def admin_i18n_data(scope, **nested)
    t(scope, default: {}).merge(nested.transform_values { |other| t(other) }).to_json
  end

  # @param before [Date, nil] The last day of a group of activities, or nil for the newest group.
  # @return [String] The id of the frame of that group on the Activity cards page.
  def share_card_activities_frame(before) = [ "share-card-activities", before ].compact.join("-")

  # Tells if a nav item points at the page that the code renders, or at a page above it.
  #
  # ⚠️ Home matches its exact path only, because each path in the admin starts with `/`.
  # @param path [String] The path of the item.
  # @return [Symbol, nil] :page for the page itself, :section for a page below it, or nil.
  def admin_nav_current(path)
    return :page if request.path == path

    :section if path != root_path && request.path.start_with?("#{path}/")
  end

  private

  # @param key [String] The key of the hidden words, below `admin.nav`.
  # @return [Hash, nil] The badge of a nav item, or nil for a count of zero, which says nothing.
  def admin_nav_badge(count, key)
    { count: count, label: t("admin.nav.#{key}", count: count) } if count.positive?
  end
end
