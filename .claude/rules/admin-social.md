---
paths:
  - "api/app/**/*social*"
  - "api/app/**/*scheduled_post*"
  - "api/app/**/*mention*"
  - "api/app/**/*story*"
  - "api/app/**/*stories*"
  - "api/app/javascript/lib/{pointer_grip,schedule_fields}.js"
  - "api/app/views/admin/social/**"
  - "api/app/services/social/{bluesky,mastodon,threads,open_graph}.rb"
  - "api/app/jobs/*_post_job.rb"
  - "api/spec/**/*social*"
  - "api/spec/**/*scheduled_post*"
  - "api/spec/**/*mention*"
  - "api/spec/jobs/*_post_job_spec.rb"
---
<!-- Last audited: 2026-12-12 -->

# The Posts page of the admin

Posts (`/social`) drafts a post, or a thread of them, for Bluesky, Mastodon, and Threads, now
or at a date and a time. The Story form of the page posts photos to the Instagram story.

- `ScheduledPost` reads the scheduled set of Sidekiq for the Home page, where the owner can post an
  item now or cancel it. The jobs of one post have the same `key`, and that key makes them one row.
  ⚠️ That set is the only copy of a scheduled post.
- A story is not a row of "Post to": the API of Meta takes only an image for one, with no words, no link,
  and no alt text. Thus it has its own form, its own controller, and its own job.
- Each photo is one story, because Meta has no carousel for stories. The job of one story adds the job of
  the next one, thus they go out in order, and a story that fails stops the ones after it.
- The frame of a photo is its only preview, and the browser draws it. ⚠️ `StoryImage` and
  `lib/story_frame.js` have the same math. `story_frame_contract_spec.rb` compares them.
- The owner refused a zoom slider and buttons on top of a picture for the share cards. The frame follows
  that: a drag, a pinch, the keys, and the Fit and Fill buttons below it.
- The page has no field for the accounts to mention. The app cannot check a name, and a wrong one tags a
  stranger.

- The link is a plain `wa-input type="url"`, and there is no list of the entries. The owner pastes a
  link. Do not add a picker of the articles. The card of a post comes from the `og:` tags of
  whatever page the link names, thus a link to another site needs no more code, and a list would
  cover this one site only.
- The picture is a proxy of ours, and never the `og:image` itself, because `img-src` is `:self`.
  `GET /social/preview/image` sends it, as the Course maps page proxies a Mapbox render.
- The parameter of that proxy is the URL of the page, and not of the picture. Thus a caller cannot
  name any URL for this app to get: the picture is always the one that the `og:` tags of that page
  name.
- Do not add a Bluesky threadgate or postgate control. The owner read those options and refused
  them. This page has no control for one network alone.
- The danger of a mention is not a mention that does nothing. It is a mention that tags a stranger.
  `@tony.bsky.social` is correct at Bluesky, and Threads reads `@tony` in it and tags whoever holds
  that name. Nothing reports that.
- The map of the mentions is part of the draft, and nothing stores it. It goes out with the form and
  it is gone after the post. There is no directory, no Redis key, and no admin page: a handle that a
  store holds goes out of date, and a name is needed for one draft only.
- A thread that fails part of the way through leaves the posts above it published, on that network
  only. This is accepted: the alternative is to delete posts that are already public, and a reader
  may have replied to one. Each other network has its own chain and is unaffected.
