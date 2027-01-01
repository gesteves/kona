<!-- Last audited: 2026-12-12 -->
# api/ — Kona widget API

Each feature keeps its rules in comments at the code that they guard. Read those comments before
you change a feature. This file holds only the rules that no one file shows.

## The two hosts

The origin answers on two host names: the public host, which `API_HOST` names, and the admin host.
`config/routes.rb` keeps them apart, and its comment gives the rule for a new route.

## Security rules

Each rule below protects a boundary. Do not remove one, and do not make one weaker.

- A webhook controller does not use the bearer token: a sender cannot have our token, thus each one
  uses the HMAC method of its own service.
- `ApplicationService#download` reads a URL in fragments and stops at a byte limit. Use it for each
  body whose size another site decides, for example an `og:image`: the worker is a 512MB VM. It also
  refuses a URL that is not public, and it checks each redirect hop (`PublicAddress`).
- ⚠️ `OwnerFacing` sets `no-store`, `noindex`, and the CSP on each page for the owner. An admin
  action must never call `cache_widget`.
- ⚠️ `MAPBOX_SECRET_TOKEN` has `tilesets:write`, and it must never reach a browser. The location map
  uses `MAPBOX_ACCESS_TOKEN` only. The images of the cards and of the course maps come from the server.
- ⚠️ Never change the `ENCRYPTION_SALT` of a store. The salt is part of the key, thus a new salt
  makes each stored secret unreadable and each card says "not connected".
- Turnstile protects the JSON path of the contact form only, and that is accepted.
  `app/controllers/api/contact_controller.rb` gives the reason. Thus do not remove the honeypot,
  Akismet, the length limits, or the throttle on `X-Kona-Client-IP`.
- No Strava data goes to the LLM. The only Strava data on a public page is the monthly totals of
  the activity-stats widget: sums, and never one activity.
- The route of a card and of a course map comes from Intervals.icu, and never from Strava.

## Conventions

A view in `app/views/widgets/` renders a plain HTML fragment. Each helper in `app/helpers/` is a
format function or a selection function: each method takes its data as an argument, and no method
reads an instance variable of a controller. The state of a request is in a presenter
(`app/presenters/`), which takes its data as constructor keyword arguments. When the body of a
controller needs a helper, it calls that helper through the `helpers` object and it does not
`include` the module.

A widget action gets its data from a service, calls `cache_widget(ttl:)`, and then renders an ERB
fragment. When the data is not available, use `render_empty` and do not raise: the live-update
controller of the site then removes the placeholder.

Use Sidekiq directly (`Sidekiq::Job`, and not ActiveJob), in `app/jobs/`. Each job inherits from
`ApplicationJob`, and its comment gives the retry rule.

- No service uses a Redis `SCAN`, because the Sidekiq queues share this keyspace. A record that code
  must list goes in one hash, as `contact:spam` and `maps:tracks` do.
- An admin page that renders at each load makes no upstream request. It reads its state from Redis,
  thus an upstream failure is not in the path of the navigation.
- Each call to another service inside an admin request needs its own timeout. The request has a
  20-second rack-timeout, and its exception is not a `StandardError`, thus `safely` does not catch
  it.
- The traffic of this site is too small for an A/B test. The `rake related:*` and `rake trending:*`
  reports are the only method to know if a change to `TrendingArticles` or `RelatedArticles` helped.

## What Redis holds, and what a person must back up

That one instance holds three kinds of data, and only the first kind comes back by itself:

1. The cache. `ApplicationService#cached_json` writes each key, and `font-awesome:icon:*` and
   `blurhash:svg:*` are the two large families. Each key has a TTL.
2. The locks and the idempotency records, for example `build:trigger_lock`, `threads:published:*`,
   `instagram:published:*`, `instagram:stories:*`, and `mastodon:status:*`, and the photos of a
   draft on the Posts page, `social:photo:*`, and the draft of each scheduled post,
   `social:scheduled-draft:*`.
   `share_cards:*` holds the share cards and the settings of the owner for them, for 90 days, and the
   map of an activity on the Home page, for 7 days. `course_maps:*` holds the same for the course maps,
   and a full-size image for 2 minutes only.
   `mastodon:api-version:*` holds the API version of the Mastodon instance, for 7 days.
   `contentful:thumbnails:*` holds the small pictures of the Images page, for 7 days.
   `build:published_at` and `location:name` are for the nav of the admin, and each one comes back at
   the next deploy or the next save.
   Each key has a TTL. `contentful:uploads`, the history of the Images page, is the one
   exception: it has no TTL. `UploadLibrary#stage` prunes it, and it is not the only copy of
   anything.
3. ⚠️ The durable records. This Redis is their only copy: `contact:spam`, `maps:tracks`, each
   `*:credentials` hash, `whoop:<client id>:refresh_token`, `strava:subscription_id`,
   `location:current`, `standard_site:did`, and `standard_site:fingerprints`. None of them has a
   TTL.

⚠️ `maxmemory-policy` is `volatile-lru` for that reason, and `redis/fly.toml` gives the full text.
`noeviction` refuses each write at the cap, and that includes the credential write that a reconnect
needs. `volatile-lru` removes a key with a TTL only, thus it cannot touch group 3. `maxmemory`
applies to the full instance and not to one logical database. Thus a second `db` index is not a way
to give the cache its own limit.

⚠️ `rake redis:export` is the only backup. Nothing runs it for you, and the fly volume has no
replica. It names each key of group 3 from a constant and it uses no SCAN. `rake redis:import` reads
the file back, and it refuses a key that already holds data unless you give `FORCE=1`. The file
holds each secret as Redis holds it, encrypted with `secret_key_base`. Thus an import needs the same
`RAILS_MASTER_KEY`: with a different key, each card says "not connected" and nothing raises. Keep
the file off the repository.

## Tools and gates

There is one native dependency: libvips (`brew install vips`). `ruby-vips` opens it at the boot of
Rails, thus `rspec` and `bin/dev` both fail without it. `web/` needs the same library.

Before a commit and before a deploy, `bundle exec rspec` passes. This rule has no exception.

CI runs RuboCop, Brakeman, bundler-audit, and `npm audit`, and the deploy needs all four to pass.
For a Brakeman report that you checked and that is not true, add `config/brakeman.ignore`. Do not
make the code weaker.

### Testing

A spec asserts the markup that the app rendered and the cache headers.

The specs need no Redis server, because `spec/support/mock_redis.rb` replaces `$redis`. A new Redis
client that does not go through `$redis` needs its own mock, because CI has no Redis service.
