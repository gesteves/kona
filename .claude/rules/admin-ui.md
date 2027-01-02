---
paths:
  - "backend/app/views/admin/**"
  - "backend/app/views/layouts/**"
  - "backend/app/controllers/admin/**"
  - "backend/app/presenters/{admin_nav_presenter,connected_app_list,connected_app_presenter,contentful_upload_presenter,home_presenter,latest_activity_presenter,location_presenter,course_map_presenter,share_card_activity_presenter,share_card_presenter,social_presenter,spam_message_presenter,story_presenter}.rb"
  - "backend/app/helpers/{admin,icons}_helper.rb"
  - "backend/app/javascript/**"
  - "backend/config/locales/**"
  - "backend/spec/requests/admin/**"
  - "backend/spec/presenters/{admin_nav,connected_app,contentful_upload,home,latest_activity,location,social,spam_message}_presenter_spec.rb"
  - "backend/spec/support/translation_helpers.rb"
---
<!-- Last audited: 2026-12-12 -->

# The admin UI of `backend/`

Each user-facing word of the admin is in `config/locales/en.yml`, below `en.admin.*`.
A view uses the lazy key of its own path (`t(".title")` in `admin/spam/index.html.erb` reads
`en.admin.spam.index.title`), and a file below `app/views/layouts/` uses the full key, because it
renders from more than one page. A presenter, a controller, and a helper use the full key, and a
presenter calls `I18n.t` and not the bare `t`. Write no user-facing word in an ERB file, in a Ruby
method, or in a JS file.

- This is for one place for the copy, and not for a second language. A spec asserts
  `I18n.t("admin.…")` and never the words, thus a change to a word breaks no spec. That is the
  purpose. `spec/support/translation_helpers.rb` has `t_before`, for a message where an
  interpolated value — a date, a count — is the thing that the spec must prove.
- Only the words move. An icon id, a path, a CSS class, a `data-` hook, a DOM id, and a Web
  Awesome `variant` stay in the code. `ConnectedAppPresenter::ICONS` stays there for that reason.
- A DOM id must never come from a translated word. The caption of a nav group takes its id
  from the `:key` of that group, and `aria-labelledby` points at it. An id from the label would
  move when a person changes a word.
- Each key is a complete sentence. Do not join one from a label and a fragment. Where a part
  is optional — a date, the "with the Bluesky handles" clause — there are two keys and the code
  selects one. `admin.social.errors.*` has a `single` form and a `numbered` form for that reason.
- The widget views and the widget presenters are not part of this rule. `WeatherSummaryPresenter`,
  `WhoopPresenter`, `EventWeatherPresenter`, and `UpcomingRacesPresenter` render public-site copy,
  which is part of the markup contract with `web/` and which the edge caches. Leave it in the code.
- The words that a Stimulus controller renders come from the same file. JavaScript cannot read
  `en.yml`, thus `AdminHelper#admin_i18n_data(scope, **nested)` writes the subtree into a
  `data-admin-i18n` attribute and `app/javascript/lib/i18n.js` reads it, does the `one`/`other`
  choice, and puts each `%{name}` value in.

The stack: Turbo, Stimulus, and Web Awesome, and the server renders each page. There is no SPA
framework and no separate front-end app, on purpose. One set of components across `web/` and
`backend/` keeps the design system as one. When one screen truly needs state in the browser, add it as
an island: install the npm package, import it in `app/javascript/admin.js`, and start it from the
`connect()` of a Stimulus controller. The pipeline accepts that with no change.

The styles are Sass, with one BEM block in each partial below `app/javascript/styles/`, and
`admin.scss` imports them.

- Do not use `<wa-icon>`. It finds each icon through a base path or a Font Awesome kit code,
  and neither one is in this configuration. The npm package has no icon file, thus each icon is
  empty and it gives no message. Use `icon_svg(family, style, id)`, and always with `raw`: it
  returns a plain String, and without `raw` ERB escapes the markup and the page shows it as text.
  For an icon in a slot of a component (`start` or `end` on `<wa-button>`, and `icon` on
  `<wa-callout>`), use `slotted_icon_svg(family, style, id, slot:)`, which returns a safe buffer and
  needs no `raw`.
- ARIA on a `wa-*` host does not reach the element in its shadow root. `<wa-button>` renders
  its own `<button>` or `<a>`, and it sends `href`, `target`, `rel`, and `type` to that element but
  no ARIA. `icon_svg` also marks each SVG `aria-hidden`. Thus an `aria-label` or an `aria-current`
  on the host does nothing for a screen reader. Put the name or the state in the content of the
  slot, in a `wa-visually-hidden` span. The current item of the nav and the More button of the tab
  bar both do that. `<wa-badge>` has the `status` role, thus the name of a link does not include its
  content: put those words beside the badge. Turbo is different: it *does* go into a shadow root and out of it. It finds the
  anchor in a `wa-button` through the composed path of the click, and it then finds
  `data-turbo="false"` on the host. Thus a `<wa-button href>` navigates with Drive, as a plain link
  does.
- Turbo does not read `data-turbo-frame` on a `<wa-button href>`. For a button that loads a frame, use a
  GET form with that attribute.
- A same-origin URL that redirects to a different origin needs `data-turbo="false"`. Turbo
  Drive cannot follow that redirect. It fails with no message, and the click appears to do nothing.
  Today that is the Google sign-in form, the Mastodon instance form, and each Connect button of
  Connected apps.

Use a Web Awesome component in place of a native element wherever one exists. Use its layout
utilities (`wa-stack`, `wa-cluster`, `wa-grid`, `wa-gap-*`, and `wa-visually-hidden`) and its design
tokens (`--wa-space-*`, `--wa-color-*`, and `--wa-form-control-*`) in place of CSS that a person
writes. In practice that means no `button_to`, which writes a native `<button>`. Use `form_with`
around a `<wa-button type="submit">`. The button of Web Awesome is part of its form
(`formAssociated = true`), thus it submits that form as a native button does, and this includes the
CSRF token and `_method`. A plain `<button` in the server HTML means that one came back into the
code, and the admin request specs check that there is none.

Use Sass here for what is truly ours: the layout of one page, the brand colors, and a border that
the component does not draw. A rule that repeats the appearance of a component — its corner radius,
its hover color, its focus ring, or the height of a control — means that a person did not use the
API of that component. Use `appearance`, `variant`, or `size` first, then its CSS custom properties,
then `::part()`, and write your own rule last. The same applies to the markup: when a `wa-*` element
appears to have no method for something, read its documentation before you make your own code. More
than one difficult part here is documented behavior: the navigation slot of `<wa-page>`, the form
association, and `::part(base)`.

The package has its own documentation. Read it, and do not use an API from memory. That
documentation is the source of the examples of the vendor, and its version is the version that you
installed:

- The skills of the vendor are on the disk at
  `node_modules/@web.awesome.me/webawesome-pro/dist/skills/`. There is one
  `webawesome/references/components/<name>.md` for each component, with its attributes, its slots,
  its parts, and its events. `webawesome/references/utilities/` and `tokens/` list the utilities
  and the tokens, and `webawesome-design/` covers the layout and the theme.
- When neither one has the answer, read the source and the styles of the component
  (`dist/components/<name>/` and `dist/chunks/*.js`). That is the only place with the shadow-DOM
  behavior above.

The nav. `AdminHelper#admin_nav_groups` has each link one time, and `AdminNavPresenter` has the state
that the nav shows. `Admin::BaseController` makes that presenter for each page, thus each value in it
must come from Redis or from the environment.

- The desktop shows the nav as the sidebar. A phone shows a tab bar (`layouts/_admin_tab_bar`) and a
  More sheet, which is the drawer of `<wa-page>` with the same markup as the sidebar.
- An item with `:tab` is in the tab bar, and `wa-desktop-only` keeps it out of the sheet. Thus a phone
  has each link one time. Do not add a second drawer or a second copy of the nav.
- The status of the site and the Republish form are in `layouts/_site_status`, at the end of the nav.

The look. `_tokens.scss` sets the colors and the fonts, on the tokens of Web Awesome. Lato and IBM Plex
Sans Condensed have the weights 400 and 700 only, and they come from the bundle, because the CSP permits
no other host.

The Home page. It shows what needs the owner, the newest activities, and what goes out next.

- ⚠️ Home is the destination of each sign-in. `HomePresenter` takes values from Redis or from the
  environment only, and a frame gets the activities from Intervals.icu.
- The entries of a `<wa-dropdown>` name a form or a dialog by its id, and `menu_controller.js` submits
  the one and opens the other. An action that publishes in public, or that deletes the only copy, gets
  a dialog.
- "Done today" and "Going out" add no record: each time comes from a record that a different part of
  the app writes.

Each admin page uses the same parts. Keep a new page the same:

- `<main>` is a `wa-stack wa-gap-xl`. Thus a page sets no margin between its blocks.
- `layouts/_page_header` makes the tab title, the back link, the `<h1>`, and the lead text.
  Home hides its title with `visually_hidden`.
- A list of items is a `plain-list` of rows with a line between them, and not of cards. The
  Activities, Images, and Connected apps pages do that.
- A page that goes to each edge of the window (the two editors, Location, Spam) is in the `:has()` list of
  `_admin-main.scss`, and it makes its own `<h1>` or puts the header in its own grid.
- The card editor and the map editor share `_editor-layout.scss`, the partials `_map_handle`,
  `_image_states`, and `_hidden_parts` of `admin/share_cards`, and the `share_card`, `card_map`, and
  `map_preview` controllers.
- A file picker is a `<wa-file-input class="drop-zone">` with `admin/shared/_drop_zone`.

A form is a `wa-stack wa-gap-l`, and its buttons go in a `wa-cluster wa-gap-s` at its end. Each
button and each callout has an icon. A delete button on a row is `neutral`, and red is for the
confirm button in its dialog only, because the brand color is red.

The messages. Each message that an action gives is a toast, and there is no flash callout.

Text that stays on a page is a different thing, and it is correct. An empty state (Spam, an activity with no map), a
`<wa-callout>` with a warning about the configuration (Location, Images), and the error of one app or
one row (Connected apps, a failed image) are all true at each load of that page. A toast goes
away after some seconds and never comes back, thus do not change one of those into a toast.

## The admin specs

An admin spec asserts `I18n.t("admin.…")`, and never the words. Each user-facing word of the
admin is in `config/locales/en.yml`, thus a change to the copy must break no spec.

- A literal stays only where that literal is the thing that the spec proves: a path, a piece of
  markup, `<button`, a secret that must be absent, and the escaped `<script>` payload of the spam
  page.
- A body assertion escapes the translation (`ERB::Util.html_escape(I18n.t(…))`), because ERB
  escaped the apostrophe of "didn't". A `flash` assertion compares the raw string.
- `t_before(key, :placeholder)` in `spec/support/translation_helpers.rb` gives the words before an
  interpolation. Use it where the value — a date, a count — is behaviour that the spec must prove
  and the words around it are copy.
- Never assert that a translation equals its own key. Such a spec proves nothing and it puts
  the copy back in two files.
