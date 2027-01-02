<!-- Last audited: 2026-12-12 -->
# Kona — monorepo guide

This file gives the contract between the two apps, and the changes in the repo that need a change
in the Cloudflare zone.

Run the commands of each app from its own directory (`backend/` or `web/`).

`backend/` is the Rails app: the widgets, the webhooks, the jobs, and the admin. Its app on fly has the
name `kona-api`. In this repo, "API" means only its public host and its `/api/*` endpoints, which
`API_HOST`, `API_TOKEN`, and `KONA_API_URL` name.

`redis/` holds the `fly.toml` of `kona-redis`. That Redis is the cache and the Sidekiq queues of the
backend. ⚠️ It is also the only copy of some records, and `backend/CLAUDE.md` lists them.

⚠️ A `.env` on your own machine must never hold a production value, and this includes each
`REDIS_URL`. Both `.env.example` files give the reason. Use the local Redis that `overmind start`
runs.

Nothing in `utilities/` goes to production. Do not make `web/` or `backend/` depend on a file there, at
build time or at request time. `.github/workflows/utilities.yml` gives the reason.

## Local development

`overmind start` runs the full stack against the local backend. `cd web && bundle exec middleman` runs
the site alone, against the deployed backend. `Procfile.dev` and `.overmind.env` give the details.

The backend writes its log to `backend/log/development.log`, and not to its overmind pane.

A group of `ActionController::RoutingError` messages at the first page load of the backend in
development is a reload race of Rails. It is not a bug. Ignore it.

## Duplicated across the two apps

The logic in this table is in both `backend/` and `web/`, because it renders markup that goes onto the
same page. A difference between the two changes the typography, or the behavior of a link, in the
middle of a page. Most of these files do not name their copy, thus read this table before you
change one:

| Logic | backend | web |
|---|---|---|
| `markdown_to_html` + `smartypants` + `heading_text` | `helpers/markdown_helper.rb` | `lib/helpers/markdown_helpers.rb` |
| `clock_icon_svg` | `helpers/icons_helper.rb` | `lib/helpers/icon_helpers.rb` |
| `article_permalink_timestamp` | `helpers/articles_helper.rb` | `lib/helpers/article_helpers.rb` |
| Canonical article path | `services/articles/article_attributes.rb` | `lib/data/contentful.rb` |
| `units_tag` / `add_unit_data_attributes` | `helpers/markup_helper.rb` | `lib/helpers/markup_helpers.rb` |
| `fix_degrees` | `helpers/text_helper.rb` | `lib/helpers/text_helpers.rb` |
| Cover image URL and its `<img>` | `helpers/images_helper.rb` | `lib/helpers/image_helpers.rb` |
| The blurhash placeholder | `services/contentful/blurhash_placeholder.rb` | `lib/helpers/blurhash_helpers.rb` |
| The card `sizes` and its widths | `config/srcsets.yml` | `data/srcsets.yml` |
| `article_click_classes` + `ARTICLE_CLICK_EVENT` | `helpers/plausible_helper.rb` | `lib/helpers/site_helpers.rb` |
| `upcoming_races`, `event_collection_variant`, `event_timestamp_tag`, `parse_event_date` | `helpers/events_helper.rb` | `lib/helpers/event_helpers.rb` |
| `live_update_attrs` | `helpers/live_update_helper.rb` | `lib/helpers/site_helpers.rb` |

⚠️ The cover image of a card is in two places, and no check compares its `<img>` attributes. The
backend renders the card of the trending widget, the build renders each other card, and the two go on
the same page. The `sizes` list, the widths, and the attributes must be the same.
`srcsets_contract_spec` compares the `sizes` and the widths, and `widget_markup_contract_spec`
compares the outer element of the collection only.

## Code style

- Write each comment, all the inline documentation, and each change to an agent document in
  ASD-STE100 Simplified Technical English, and keep it short. Use the active voice, a simple tense,
  one topic in each sentence, and a maximum of 25 words in a sentence. Use the approved words:
  *get*, not "fetch"; *make*, not "build"; *need*, not "require"; *check*, not "verify"; *because*,
  not "since"; *for example*, not "e.g.". The technical names and verbs of this domain are
  permitted: cache, render, parse, proxy, enqueue, and more. Do not use an `-ing` clause, an idiom,
  or a long aside between dashes.
- Document each method or function with RDoc or YARD in Ruby, and with JSDoc in JS and TS: what it
  does, its parameters, and its return value.
- Do not write history: no changelog, no story of a migration, no "this used to be…", no record of a
  measurement, and no note about a method that a person tried and then removed. Those belong in git.
- Give a reason only when that reason is necessary: a rule that the code does not show, and that a
  probable "improvement" would break. Use one sentence or two, with a ⚠️.
- Each warning has one home: a comment at the code that it guards.

## Commit messages and PR titles

⚠️ Never start a commit message or a PR title with a Conventional Commits prefix, for example
`fix(api):`, `feat:`, or `chore(deps):`. Start with a capital letter and a verb: "Center the domain on
the logo of the share cards". Many older commits have a prefix. Do not copy them.

## Production domains — never hardcode

⚠️ Never write a production host name at any place: not in the code, a comment, a document, an
example, a test, or the CI configuration. This applies to the public site host, the public API
host, the admin host, and the fly.io origin host. Each one comes from the configuration:

- The API origin: `KONA_API_URL`. The web build, the `/widgets/*` proxy, and the Slack link of the
  CI of the backend use it.
- The public API host: `API_HOST`, in the backend. The route constraint uses it to keep each route for
  the owner off that host. Give the host name only, with no scheme.
- The site URL: `URL` in web, and `SITE_URL` in the backend.
- The Whoop redirect: `WHOOP_REDIRECT_URI`. It must name the admin host, because the callback route
  does not exist on the public API host.

Where you need an example host name, use `https://<your-app-host>/…`. The one exception is the first
line of the root `README.md`, which no code reads.

## Cloudflare sits in front of everything

⚠️ No file in this repo configures the zone. Read the live configuration with the `cf` CLI. Read
`docs/cloudflare.md` before you change the zone, and when you debug a 403, a 525, an image that does
not load, or an old page or widget from the cache. It gives the reason for each rule, and the order
of the steps for the image mirror.

⚠️ Each change below needs a change in the zone, and no file in the repo tells you:

- A Contentful widget below a new top-level namespace of `/widgets/` needs a change to the
  `Cache-Tag` rule. Without it, the widget serves old content for all time.
- A new top-level page with the slug of a prefix that the scanner rule blocks, for example `config`
  or `deploy`, gives a 403.
- A new host name that machines call needs an entry in the SBFM skip rule. Without it, SBFM blocks
  its callers.

When a request to an origin gives a 525, read `fly certs list -a kona-api` first. Cloudflare proxies
each host, thus fly cannot renew a certificate without two more DNS records.

## How the two apps connect

`web/src/api-proxy.ts` proxies `/widgets/*` and `POST /api/contact` from the site host. Its comments
give the rules of that proxy.

- ⚠️ `API_TOKEN` must be in the secrets of the Worker in the dashboard, and it must be the same as
  the token of the backend. If it is not, each widget gets a 401 on the full site.
- The path alone is the key of the edge cache: no query parameter, and no value for each user. Put
  each input of a widget in the path.

## The cross-app HTML contract (most important)

The backend gives HTML fragments that replace a placeholder element in the static site. Thus the markup
must have the same structure in the two apps.

- ⚠️ The outermost element of the backend fragment must have `data-controller="live-update"` and
  `data-live-update-url-value`. Without them, it gets no new content after the first swap.
- ⚠️ The fragment must not have the placeholder flag (`data-live-update-placeholder-value`) or the
  `static` flag. With the placeholder flag, a short fetch failure deletes content that the page
  shows. With the `static` flag, each swap fetches again, with no end.
- Its tag, its CSS class names, and its DOM shape must be the same as in the placeholder.
- An empty response makes the controller remove the element. That is the "no data" answer, on
  purpose: do not change it into markup. A non-2xx status and a network error remove a placeholder
  only.
- `live_update_attrs(url, placeholder: false)` marks a web element that the build renders with real
  content. Today that is the upcoming-races section only. It gets the `static` flag, and never the
  placeholder flag. `web/lib/helpers/site_helpers.rb` gives the reason.

`backend/spec/contracts/widget_markup_contract_spec.rb` compares the outer element of each pair.

⚠️ Each backend spec that reads a `web/` file needs that path in the `paths:` of
`.github/workflows/backend.yml`. Without it, no check runs on the edits that break the contract most
often.

The shared CSS is in `web/source/stylesheets/components/`. The backend fragments use the classes of
`_collection.scss`, `_entry.scss`, `_event.scss`, `_stats.scss`, `_weather.scss`, and also
`sr-only`. The two apps own those five files together.

⚠️ When you change the markup, the class names, or the DOM shape of a widget, edit the web
placeholder and the backend view together.
