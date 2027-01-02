# Connects an Instagram account, keeps its token alive (refer to MetaAccount), and posts an image to
# its story, and a comment on that story.
#
# ⚠️ The account must be a Business or a Creator account, and the Meta app must list it. The API has no
# access to a personal account.
# @see https://developers.facebook.com/docs/instagram-platform/content-publishing
class Instagram < ApplicationService
  include MetaAccount

  CREDENTIALS = InstagramCredentials
  # The prefix of the environment variables of the app.
  # ⚠️ The Instagram app id of a Meta app is not its Threads app id.
  ENV_PREFIX = "INSTAGRAM".freeze
  # The prefix of the grant types of Meta.
  GRANT_PREFIX = "ig".freeze
  # The field of `/me` that holds the id for a post.
  PROFILE_ID = :user_id
  REFRESH_LOCK_KEY = "instagram:refresh_lock".freeze

  AUTHORIZE_URL = "https://www.instagram.com/oauth/authorize".freeze
  CODE_URL = "https://api.instagram.com/oauth/access_token".freeze
  GRAPH_URL = "https://graph.instagram.com".freeze
  API_URL = "https://graph.instagram.com/v27.0".freeze

  # ⚠️ A change here needs a new authorization by the owner, because a token keeps the permissions
  # that made it.
  SCOPES = "instagram_business_basic,instagram_business_content_publish,instagram_business_manage_comments".freeze

  # How long the id of a container and the mark of a published story stay in Redis. ⚠️ It is longer
  # than the retry window of InstagramStoriesPostJob. A shorter TTL lets a late retry post the story again.
  STATE_TTL = 25 * 60 * 60

  # Meta GETs and processes the image after it makes the container, thus the code polls the status.
  CONTAINER_POLL_SECONDS = 3
  CONTAINER_POLL_ATTEMPTS = 12

  # The code of Meta for a token that it refuses.
  AUTH_ERROR = 190

  # A call that Meta refused with a 4xx, thus it changed nothing.
  class RefusedError < RuntimeError; end

  # Publishes one image to the story, in the two steps that Meta needs: it makes a media container,
  # then it publishes that container.
  #
  # ⚠️ `idempotency_key` is what makes a retry safe, because Meta gives no header for that. Redis keeps
  # the id of the container below it, thus a retry publishes the same container.
  #
  # A story of the API takes no alt text and no caption. Refer to #post_comment! for its comment.
  # @param image_url [String] A JPEG of 9:16. Meta GETs it, thus it must be public.
  # @param idempotency_key [String] A value that is the same for each attempt.
  # @return [String, nil] The id of the story, or nil when the answer to the publish did not arrive.
  # @raise [PermanentError] When no usable account is connected, or when Meta refuses the token.
  # @raise [RuntimeError] At each other failure, thus the job does the work again.
  def post_story!(image_url:, idempotency_key:)
    check_account!

    published = "instagram:published:#{idempotency_key}"
    return $redis.get(published).presence if $redis.exists?(published)

    stored = "instagram:container:#{idempotency_key}"
    container = $redis.get(stored).presence
    unless container
      container = create_story(image_url)
      $redis.set(stored, container, ex: STATE_TTL)
    end

    # ⚠️ A container that is already PUBLISHED is a success: the answer to the attempt that published
    # it did not arrive. A second publish would fail or post again.
    story_id = publish(container) unless wait_for(container, stored) == "PUBLISHED"
    $redis.set(published, story_id.to_s, ex: STATE_TTL)
    $redis.del(stored)
    story_id
  end

  # Posts a public comment on a story of the account.
  #
  # ⚠️ Meta gives no idempotency key and no method to find a comment of a story. Thus the mark goes in
  # Redis BEFORE the call, and only a clear refusal removes it. After a lost answer, a second attempt
  # could post the comment two times.
  # ⚠️ A story takes a comment, but the documents of Meta do not say so. Thus Meta can stop this with no
  # notice.
  # @param story_id [String] The id from #post_story!.
  # @param message [String]
  # @param idempotency_key [String] A value that is the same for each attempt.
  # @return [void]
  # @raise [PermanentError] When no usable account is connected, when Meta refuses the token, and when
  #   the comment can be public already.
  # @raise [RefusedError] When Meta refuses the comment, thus the job can try again.
  def post_comment!(story_id:, message:, idempotency_key:)
    check_account!

    mark = "instagram:comment:#{idempotency_key}"
    return unless $redis.set(mark, "1", nx: true, ex: STATE_TTL)

    begin
      call(:post, "#{story_id}/comments", body: { message: message })
    rescue RefusedError, PermanentError
      $redis.del(mark)
      raise
    rescue StandardError => e
      raise PermanentError, "The comment on the Instagram story #{story_id} can be public already: #{e.message}"
    end
    nil
  end

  private

  # @return [void]
  # @raise [PermanentError] When no account can take a post.
  def check_account!
    raise PermanentError, "Instagram is not connected" unless connected?
    raise PermanentError, "The Instagram token expired; connect the account again" if expired?
  end

  # @return [String] The id of the new container.
  def create_story(image_url)
    call(:post, "#{@credentials.user_id}/media", body: { media_type: "STORIES", image_url: image_url })
      .fetch(:id) { raise "Instagram gave no container id" }
  end

  # Waits until Meta has processed the container.
  #
  # ⚠️ A container that failed can never publish. The code removes its id before it raises, thus the
  # retry makes a new one. After each other failure the id stays, thus the retry waits for the same one.
  # @param stored [String] The Redis key that holds the id of the container.
  # @return [String] "FINISHED" or "PUBLISHED".
  def wait_for(container, stored)
    CONTAINER_POLL_ATTEMPTS.times do |attempt|
      state = call(:get, container, query: { fields: "status_code,status" })
      case state[:status_code]
      when "FINISHED", "PUBLISHED" then return state[:status_code]
      when "ERROR", "EXPIRED"
        $redis.del(stored)
        raise "Instagram could not process the story: #{state[:status].presence || state[:status_code]}"
      end

      sleep CONTAINER_POLL_SECONDS unless Rails.env.test? || attempt == CONTAINER_POLL_ATTEMPTS - 1
    end

    raise "The Instagram container #{container} is still not ready"
  end

  # @return [String, nil] The id of the story.
  def publish(container)
    call(:post, "#{@credentials.user_id}/media_publish", body: { creation_id: container })[:id].presence
  end

  # Calls the API with the token of the account.
  # @param method [Symbol] :get or :post.
  # @param path [String]
  # @param options [Hash] The options that go to HTTParty.
  # @return [Hash] The parsed body.
  # @raise [PermanentError] When Meta refuses the token.
  # @raise [RefusedError] At each other 4xx.
  # @raise [RuntimeError] At each other error.
  def call(method, path, **options)
    response = HTTParty.public_send(method, "#{API_URL}/#{path}",
                                    headers: { "Authorization" => "Bearer #{@credentials.access_token}" },
                                    timeout: REQUEST_TIMEOUT, **options)
    return parse_json(response).to_h if response.success?

    error = "Instagram refused #{method.upcase} #{path}: #{error_message(response)}"
    raise PermanentError, error if auth_error?(response)
    raise RefusedError, error if response.code.between?(400, 499)

    raise error
  end

  # @return [Boolean] True when only a new authorization corrects the error.
  def auth_error?(response)
    body = JSON.parse(response.body.to_s)
    body.is_a?(Hash) && body["error"].is_a?(Hash) && body["error"]["code"] == AUTH_ERROR
  rescue JSON::ParserError
    false
  end
end
