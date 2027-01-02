---
paths:
  - "backend/app/**/*social*"
  - "backend/app/**/*scheduled_post*"
  - "backend/app/**/*mention*"
  - "backend/app/**/*story*"
  - "backend/app/**/*stories*"
  - "backend/app/javascript/lib/{pointer_grip,schedule_fields}.js"
  - "backend/app/views/admin/social/**"
  - "backend/app/services/social/{bluesky,mastodon,threads,open_graph}.rb"
  - "backend/app/jobs/*_post_job.rb"
  - "backend/spec/**/*social*"
  - "backend/spec/**/*scheduled_post*"
  - "backend/spec/**/*mention*"
  - "backend/spec/jobs/*_post_job_spec.rb"
---
<!-- Last audited: 2026-12-12 -->

# The Social page of the admin

Social (`/social`) drafts a post, or a thread of them, for Bluesky, Mastodon, and Threads, now
or at a date and a time. The Story form of the page posts photos to the Instagram story.

- `ScheduledPost` reads the scheduled set of Sidekiq for the Home page, where the owner can post an
  item now or cancel it. The jobs of one post have the same `key`, and that key makes them one row.
  ⚠️ That set is the only copy of what goes out.
- `ScheduledDraft` keeps the draft of a scheduled post as the owner typed it, for "Edit post" on Home.
  The submit of an edit removes the old jobs and adds new ones with new keys. ⚠️ A network whose old job
  is gone has the post already, thus it gets no new job.
- A story has no edit.
- "Draft post" in the card editor opens this page with `?photo=<id>`. The photo goes in the post form and
  in the Story form, and the owner selects one of them.
- The preview is beside the form, and it shows one network at a time. The server makes its text at each
  pause of the owner. Do not make that text in the browser.
- The two forms share `_action_bar.html.erb`. ⚠️ Its time fields are in the zone of the browser.
- A story is not a row of "Post to": the API of Meta takes only an image for one, with no caption, no link,
  and no alt text. Thus it has its own form, its own controller, and its own job.
- Each photo is one story, because Meta has no carousel for stories. The job of one story adds the job of
  the next one, thus they go out in order, and a story that fails stops the ones after it.
- The comment of a photo goes on its story after the story is public, in `InstagramCommentJob`. It goes out
  as the owner typed it, and a failure stops no story. ⚠️ Meta has no idempotency for a comment, thus an
  attempt with no clear answer does not try again.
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
  `GET /social/preview/image` sends it, as the map editor proxies a Mapbox render.
- The parameter of that proxy is the URL of the page, and not of the picture. Thus a caller cannot
  name any URL for this app to get: the picture is always the one that the `og:` tags of that page
  name.
- "Post settings" opens a dialog with the settings of each ticked network: who can see, reply, and quote,
  and the topic of Threads. They apply to the whole thread. Each new draft starts from
  `SocialSettings::DEFAULTS`, and the page keeps no choice of an earlier draft. A setting of one network
  goes in this dialog, and not in the form.
- `SocialSettings#payload` says which settings go on the first post only, and which go on each post.
  ⚠️ Meta does not say if a Threads reply inherits `reply_control` or `enable_reply_approvals`. Thus each
  post has them.
- A job or a `ScheduledDraft` with no settings uses the defaults. Keep this when you add a setting.
- The danger of a mention is not a mention that does nothing. It is a mention that tags a stranger.
  `@tony.bsky.social` is correct at Bluesky, and Threads reads `@tony` in it and tags whoever holds
  that name. Nothing reports that.
- The map of the mentions is part of one draft. The only copy that the app stores is the one in the
  `ScheduledDraft` of a post that waits, and it goes away with that post. There is no directory and no
  admin page, and no draft reads the map of another one: a handle that a store holds goes out of date.
- A thread that fails part of the way through leaves the posts above it published, on that network
  only. This is accepted: the alternative is to delete posts that are already public, and a reader
  may have replied to one. Each other network has its own chain and is unaffected.
