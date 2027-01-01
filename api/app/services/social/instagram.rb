# Connects an Instagram account, keeps its token alive (refer to MetaAccount), and posts an image to
# its story.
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
  SCOPES = "instagram_business_basic,instagram_business_content_publish".freeze

  # How long the id of a container and the mark of a published story stay in Redis. ⚠️ It is longer
  # than the retry window of InstagramStoriesPostJob. A shorter TTL lets a late retry post the story again.
  STATE_TTL = 25 * 60 * 60

  # Meta GETs and processes the image after it makes the container, thus the code polls the status.
  CONTAINER_POLL_SECONDS = 3
  CONTAINER_POLL_ATTEMPTS = 12

  # The code of Meta for a token that it refuses.
  AUTH_ERROR = 190

  # Publishes one image to the story, in the two steps that Meta needs: it makes a media container,
  # then it publishes that container.
  #
  # ⚠️ `idempotency_key` is what makes a retry safe, because Meta gives no header for that. Redis keeps
  # the id of the container below it, thus a retry publishes the same container.
  #
  # A story of the API takes no alt text and no caption.
  # @param image_url [String] A JPEG of 9:16. Meta GETs it, thus it must be public.
  # @param idempotency_key [String] A value that is the same for each attempt.
  # @return [void]
  # @raise [PermanentError] When no usable account is connected, or when Meta refuses the token.
  # @raise [RuntimeError] At each other failure, thus the job does the work again.
  def post_story!(image_url:, idempotency_key:)
    raise PermanentError, "Instagram is not connected" unless connected?
    raise PermanentError, "The Instagram token expired; connect the account again" if expired?

    published = "instagram:published:#{idempotency_key}"
    return if $redis.exists?(published)

    stored = "instagram:container:#{idempotency_key}"
    container = $redis.get(stored).presence
    unless container
      container = create_story(image_url)
      $redis.set(stored, container, ex: STATE_TTL)
    end

    # ⚠️ A container that is already PUBLISHED is a success: the answer to the attempt that published
    # it did not arrive. A second publish would fail or post again.
    publish(container) unless wait_for(container, stored) == "PUBLISHED"
    $redis.set(published, "1", ex: STATE_TTL)
    $redis.del(stored)
    nil
  end

  private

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

  # @return [void]
  def publish(container)
    call(:post, "#{@credentials.user_id}/media_publish", body: { creation_id: container })
  end

  # Calls the API with the token of the account.
  # @param method [Symbol] :get or :post.
  # @param path [String]
  # @param options [Hash] The options that go to HTTParty.
  # @return [Hash] The parsed body.
  # @raise [PermanentError] When Meta refuses the token.
  # @raise [RuntimeError] At each other error.
  def call(method, path, **options)
    response = HTTParty.public_send(method, "#{API_URL}/#{path}",
                                    headers: { "Authorization" => "Bearer #{@credentials.access_token}" },
                                    timeout: REQUEST_TIMEOUT, **options)
    return parse_json(response).to_h if response.success?

    error = "Instagram refused #{method.upcase} #{path}: #{error_message(response)}"
    raise PermanentError, error if auth_error?(response)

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
