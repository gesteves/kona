# Connects a Threads account with the OAuth2 authorization code flow, keeps its token alive, and
# posts to it.
#
# ⚠️ A Threads token expires after 60 days, and an expired one is dead for all time. There is no
# refresh token: only a refresh before that day extends it. Thus `ThreadsTokenRefreshJob` is the
# thing that keeps the connection.
# @see https://developers.facebook.com/docs/threads/get-started
class Threads < ApplicationService
  include MetaAccount

  CREDENTIALS = ThreadsCredentials
  # The prefix of the environment variables of the app.
  ENV_PREFIX = "THREADS".freeze
  # The prefix of the grant types of Meta.
  GRANT_PREFIX = "th".freeze
  # The field of `/me` that holds the id for a post.
  PROFILE_ID = :id
  REFRESH_LOCK_KEY = "threads:refresh_lock".freeze

  AUTHORIZE_URL = "https://threads.net/oauth/authorize".freeze
  CODE_URL = "https://graph.threads.net/oauth/access_token".freeze
  GRAPH_URL = "https://graph.threads.net".freeze
  API_URL = "https://graph.threads.net/v1.0".freeze

  # Each permission that the Meta dashboard of this app permits, but for `threads_trending_topics`,
  # which the owner did not enable.
  #
  # ⚠️ `threads_manage_replies` is the one that a THREAD needs: a container with a `reply_to_id` is
  # a reply. The reply guidance of Meta says that the owner of the root post needs no permission,
  # and that is not correct.
  # ⚠️ Meta answers `500` with an EMPTY body for a permission that the token does not hold, and not
  # a 403. To name the permission, GET `/{user}/threads_publishing_limit` with
  # `fields=reply_quota_usage`: it gives the same empty 500.
  # ⚠️ A change here needs a new authorization by the owner, because a token keeps the permissions
  # that made it. The owner disconnects Threads on the Connected apps page and connects it again.
  SCOPES = %w[
    threads_basic
    threads_content_publish
    threads_delete
    threads_keyword_search
    threads_location_tagging
    threads_manage_insights
    threads_manage_mentions
    threads_manage_replies
    threads_profile_discovery
    threads_read_replies
    threads_share_to_instagram
  ].join(",").freeze

  # The limit of the text of a post. Refer to .post_length for the rule that counts it. This class
  # makes no check.
  # ⚠️ The Threads text of a draft can be longer than its Bluesky text, because a mention grows the
  # text of each network by a different amount. SocialDraftValidator#post_error checks this limit
  # before it adds the job.
  MAX_CHARACTERS = 500

  # The limit of a topic tag. ⚠️ Meta permits ONE for each post, of 1 to 50 characters, and it
  # refuses a period and an ampersand. `SocialDraftValidator#topic_error` checks a draft against
  # these before the job.
  # @see https://developers.facebook.com/documentation/threads/posts
  TOPIC_MAX_CHARACTERS = 50
  # The two characters that Meta refuses in a topic.
  TOPIC_FORBIDDEN = /[.&]/

  # Who can reply to a post.
  REPLY_CONTROLS = %w[everyone followers_only accounts_you_follow mentioned_only].freeze

  # Meta refused a media container, with a 4xx status. A 5xx status is not a refusal.
  class RefusedContainerError < RuntimeError; end

  # An emoji, for .post_length: a pictograph, a flag letter, or the keycap mark.
  EMOJI = /\p{Extended_Pictographic}|\p{Regional_Indicator}|\u20E3/

  # The length that Meta counts for the text of a post.
  #
  # ⚠️ Meta counts characters, and it counts an emoji as the number of its UTF-8 bytes. Thus a post
  # with many emoji reaches the limit before 500 characters.
  # @see https://developers.facebook.com/documentation/threads/posts
  # @param text [String, nil]
  # @return [Integer]
  def self.post_length(text)
    text.to_s.scan(/\X/).sum { |cluster| cluster.match?(EMOJI) ? cluster.bytesize : cluster.length }
  end

  # @param value [String, nil] The topic as the owner wrote it.
  # @return [String] The topic with no leading "#" and no space at either end. ⚠️ The parameter of
  #   Meta takes the words alone: a "#" belongs to a tag that is IN the text, and one here would
  #   become part of the topic.
  def self.normalize_topic(value)
    value.to_s.strip.sub(/\A#+/, "").strip
  end

  # @param value [String, nil] A topic that .normalize_topic made.
  # @return [Boolean] True when Meta will take it.
  def self.valid_topic?(value)
    value = value.to_s
    value.length.between?(1, TOPIC_MAX_CHARACTERS) && !value.match?(TOPIC_FORBIDDEN)
  end

  # How long the id of a media container stays in Redis.
  # ⚠️ It is longer than the 24-hour retry window of ApplicationJob. A shorter TTL leaves the last
  # retries with no container, and each of those would make a new post.
  CONTAINER_TTL = 25 * 60 * 60
  # The time that the id of a published post stays, for a retry that comes after the publish.
  PUBLISHED_TTL = 25 * 60 * 60

  # ⚠️ Meta needs time to process a container, and it answers `400 subcode 4279009` ("The requested
  # resource does not exist") for a publish that comes too early. Thus the code polls the status
  # before it publishes. A TEXT container is usually ready at the first read.
  CONTAINER_POLL_SECONDS = 3
  CONTAINER_POLL_ATTEMPTS = 12

  # The most images in one carousel. ⚠️ A carousel needs at least 2, thus one photo is an IMAGE
  # container and not a carousel.
  # @see https://developers.facebook.com/docs/threads/posts
  MAX_CAROUSEL_ITEMS = 20

  # The limit of the alt text of one image.
  # @see https://developers.facebook.com/docs/threads/reference/publishing
  MAX_ALT_TEXT_CHARACTERS = 1000

  # Publishes one post, in the two steps that Meta needs: it makes a media container, then it
  # publishes that container.
  #
  # ⚠️ The URL is a `link_attachment` and it is NOT in the text, thus Meta renders its own preview
  # card and the URL uses none of the 500 characters.
  # ⚠️ `idempotency_key` is what makes a retry safe, and Meta gives no header for that. The code
  # keeps the id of the container in Redis below that key, thus a second attempt publishes the
  # same container and makes no second post.
  #
  # @param text [String] The body of the post.
  # @param url [String, nil] The link to attach.
  # @param idempotency_key [String] A value that is the same for each attempt.
  # @param reply_to_id [String, nil] The media id of the post above this one, for a thread.
  # @param topic [String, nil] The topic tag, with no "#".
  # @param photos [Array<Hash>] `[{ url:, alt: }, …]`, MAX_CAROUSEL_ITEMS at the most. Meta GETs
  #   each URL itself, thus each one must be public.
  # @param reply_control [String, nil] One of REPLY_CONTROLS. Nil lets everyone reply.
  # @param review_replies [Boolean] True to hide each reply until the owner approves it.
  # @param share_to_instagram [Boolean] True to share the post to the Instagram story of the owner.
  #   ⚠️ Give it for the first post of a thread only.
  # @return [String] The id of the post that Meta made.
  # @raise [PermanentError] When no usable account is connected, or when the post
  #   is empty or has too many photos. The job does not run again.
  # @raise [RuntimeError] At each other failure, thus the job does the work again.
  def post!(text:, url: nil, idempotency_key:, reply_to_id: nil, topic: nil, photos: [],
            reply_control: nil, review_replies: false, share_to_instagram: false)
    raise PermanentError, "Threads is not connected" unless connected?
    raise PermanentError, "The Threads token expired; connect the account again" if expired?
    if photos.length > MAX_CAROUSEL_ITEMS
      raise PermanentError, "Threads takes #{MAX_CAROUSEL_ITEMS} photos at the most"
    end

    text = text.to_s.strip
    raise PermanentError, "The post is empty" if text.blank? && photos.empty?

    # ⚠️ A retry can come after the publish, because Sidekiq redelivers a job whose process died
    # before the acknowledgement. The id of the published post is then the answer.
    published = $redis.get(published_key(idempotency_key))
    return published if published.present?

    container_id = container_for(text: text, url: url, key: idempotency_key,
                                 reply_to_id: reply_to_id, topic: topic, photos: photos,
                                 reply_control: reply_control, review_replies: review_replies,
                                 share_to_instagram: share_to_instagram)
    wait_for_container(container_id, key: idempotency_key)
    published, share_status = publish_container(container_id)

    # ⚠️ It remembers the post and forgets the container only after Meta published it. To forget
    # the container earlier would let a retry make a second post.
    $redis.set(published_key(idempotency_key), published, ex: PUBLISHED_TTL)
    $redis.del(container_key(idempotency_key))
    log_share(published, share_status) if share_to_instagram
    published
  end

  private

  # @return [String] The Redis key that holds the container of one attempt.
  def container_key(key) = "threads:container:#{key}"

  # @return [String] The Redis key that holds the id of the post that an attempt published.
  def published_key(key) = "threads:published:#{key}"

  # Gets the container that a previous attempt made, or makes one.
  # @param fields [Hash] The arguments of #create_container.
  # @return [String] The container id.
  def container_for(key:, **fields)
    stored = $redis.get(container_key(key))
    return stored if stored.present?

    container_id = create_container(**fields)
    $redis.set(container_key(key), container_id, ex: CONTAINER_TTL)
    container_id
  end

  # Makes the media container that gets published: TEXT with no photo, IMAGE with one, and
  # CAROUSEL with more.
  #
  # ⚠️ The text, the topic, the reply, and the settings go on THIS container, and never on a carousel item.
  # `link_attachment` is for a TEXT post only. The composer refuses photos and a link on one post.
  # @return [String] The container id.
  def create_container(text:, url:, reply_to_id: nil, topic: nil, photos: [], reply_control: nil,
                       review_replies: false, share_to_instagram: false)
    body =
      case photos.length
      when 0 then { media_type: "TEXT" }
      when 1 then image_fields(photos.first)
      else { media_type: "CAROUSEL", children: carousel_items(photos).join(",") }
      end
    body[:text] = text if text.present?
    body[:link_attachment] = url if url.present? && photos.empty?
    body[:topic_tag] = topic if topic.present?
    # ⚠️ The reply goes on the CONTAINER and not on the publish. Meta reads it only here.
    # @see https://developers.facebook.com/documentation/threads/reference/publishing
    body[:reply_to_id] = reply_to_id if reply_to_id.present?
    body[:reply_control] = reply_control if reply_control.present?
    body[:enable_reply_approvals] = true if review_replies

    share_to_instagram ? make_shared_container(body) : make_container(body)
  end

  # Makes a container that also goes to the Instagram story.
  #
  # ⚠️ Meta refuses the full container when the account has no linked Instagram account. Thus a refusal
  # makes the container again with no share: the post goes out, and only the share is lost.
  # @return [String] The container id.
  def make_shared_container(body)
    make_container(body.merge(crossreshare_to_ig: true))
  rescue RefusedContainerError => e
    container_id = make_container(body)
    Rails.logger.warn("Threads: posting with no share to the Instagram story: #{e.message}")
    container_id
  end

  # Logs what Meta said about the share to the Instagram story.
  #
  # ⚠️ It never raises. The post is out, and a retry cannot share it again.
  # @param status [String, nil] "SUCCESS" or "FAILED". Meta can also give nothing.
  # @return [void]
  def log_share(post_id, status)
    level = status == "SUCCESS" ? :info : :warn
    Rails.logger.public_send(level, "Threads: crossreshare_to_ig_status of #{post_id}: #{status || "none"}")
  end

  # @param photo [Hash] `{ url:, alt: }`.
  # @return [Hash] The fields of one IMAGE container.
  def image_fields(photo)
    fields = { media_type: "IMAGE", image_url: photo[:url] }
    alt = photo[:alt].to_s.strip[0, MAX_ALT_TEXT_CHARACTERS]
    fields[:alt_text] = alt if alt.present?
    fields
  end

  # Makes one item container for each photo, and waits until Meta has processed all of them.
  # ⚠️ Meta GETs each image here. An image that it cannot get gives ERROR, and the raise names the
  # `error_message` of Meta.
  # @return [Array<String>] The item ids, in the order of the photos.
  def carousel_items(photos)
    ids = photos.map { |photo| make_container(image_fields(photo).merge(is_carousel_item: true)) }
    wait_for_containers(ids)
    ids
  end

  # POSTs one media container.
  # @param body [Hash] The fields of the container, with no token.
  # @return [String] The container id.
  def make_container(body)
    # ⚠️ The token goes in the BODY, with each other field, and not in the query string. With the
    # token in the query, a container with a `reply_to_id` answers `500` with an empty error body.
    response = HTTParty.post("#{API_URL}/#{@credentials.user_id}/threads",
                             body: body.merge(access_token: @credentials.access_token),
                             timeout: REQUEST_TIMEOUT)
    unless response.success?
      # ⚠️ It names the fields that it sent, and never their values: the text of a post is content
      # and it does not belong in an error report.
      error = response.code.to_i.between?(400, 499) ? RefusedContainerError : RuntimeError
      raise error, "Threads refused the container (#{body.keys.join(', ')}): #{error_message(response)}"
    end

    id = parse_json(response)&.dig(:id)
    raise "Threads gave no container id" if id.blank?

    id
  end

  # Waits until Meta finished one container. Refer to #wait_for_containers.
  # @param key [String] The idempotency key that holds the container.
  # @return [void]
  def wait_for_container(container_id, key:)
    wait_for_containers([ container_id ], key: key)
  end

  # Waits until Meta has finished each container of the list. It polls all of them in one loop,
  # thus ten carousel items cost one wait and not ten.
  #
  # It raises when a container never becomes ready. The id stays in Redis, thus the retry of the
  # job waits for the same container and makes no second one.
  # ⚠️ A container in the ERROR state or the EXPIRED state can never publish. The code removes its
  # id before it raises, thus the retry makes a new container and does not poll a dead one.
  # @param ids [Array<String>]
  # @param key [String, nil] The idempotency key that holds the FINAL container. ⚠️ Give nil for
  #   carousel items: an item is not below that key, and its failure must not remove the key.
  # @return [void]
  def wait_for_containers(ids, key: nil)
    pending = ids.dup
    failures = 0
    CONTAINER_POLL_ATTEMPTS.times do |attempt|
      read_failed = false
      pending = pending.reject do |container_id|
        container = container_status(container_id)
        case container&.dig(:status)
        when "FINISHED", "PUBLISHED" then true
        when "ERROR"
          $redis.del(container_key(key)) if key
          raise "Threads could not process the container #{container_id}#{error_detail(container)}"
        when "EXPIRED"
          $redis.del(container_key(key)) if key
          raise "The Threads container #{container_id} expired"
        else
          read_failed ||= container.nil?
          false
        end
      end
      return if pending.empty?

      # ⚠️ A read that fails is not "not ready". Meta that is away must not cost the full poll of
      # 33 seconds at each attempt: three failures in a row end the poll, and the retry of the
      # job is the wait.
      failures = read_failed ? failures + 1 : 0
      raise "Threads did not answer for the container #{pending.first}" if failures >= MAX_STATUS_FAILURES

      sleep CONTAINER_POLL_SECONDS unless Rails.env.test? || attempt == CONTAINER_POLL_ATTEMPTS - 1
    end

    raise "The Threads container #{pending.first} is still not ready"
  end

  # @param container [Hash] What #container_status gives.
  # @return [String] ": <message>" when Meta gave a reason, or an empty string.
  def error_detail(container)
    message = container[:error_message].presence
    message ? ": #{message}" : ""
  end

  MAX_STATUS_FAILURES = 3

  # @param container_id [String]
  # @return [Hash, nil] `{ status:, error_message: }`, where the status is FINISHED, IN_PROGRESS,
  #   ERROR, EXPIRED, or PUBLISHED. Nil when the read fails. The caller counts the failures.
  def container_status(container_id)
    response = HTTParty.get("#{API_URL}/#{container_id}",
                            query: { fields: "status,error_message", access_token: @credentials.access_token },
                            timeout: REQUEST_TIMEOUT)
    unless response.success?
      report_upstream_error("HTTP #{response.code}", context: "Threads container status", status: response.code)
      return
    end

    container = parse_json(response)
    container.slice(:status, :error_message) if container.is_a?(Hash) && container[:status].present?
  rescue StandardError => e
    report_upstream_error(e, context: "Threads container status")
    nil
  end

  # Publishes a container.
  # @return [Array(String, String)] The id of the post, and the status of its share to the Instagram
  #   story. The status is nil for a post with no share.
  def publish_container(container_id)
    response = HTTParty.post("#{API_URL}/#{@credentials.user_id}/threads_publish",
                             body: { creation_id: container_id,
                                     access_token: @credentials.access_token },
                             timeout: REQUEST_TIMEOUT)
    raise "Threads refused to publish: #{error_message(response)}" unless response.success?

    published = parse_json(response)
    id = published&.dig(:id)
    raise "Threads gave no post id" if id.blank?

    [ id, published[:crossreshare_to_ig_status].presence ]
  end
end
