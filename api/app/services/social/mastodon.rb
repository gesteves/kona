require "uri"

# Connects a Mastodon account with the OAuth2 authorization code flow, and posts to it.
#
# ⚠️ Mastodon has no central developer dashboard, because each instance is a separate server. Thus
# this app registers itself on the instance that the owner names (POST /api/v1/apps) and keeps the
# client that the instance gives. There is no env var for this integration.
# @see https://docs.joinmastodon.org/methods/apps/
class Mastodon < ApplicationService
  # The name that the instance shows to the owner on its Authorized apps page.
  CLIENT_NAME = "Kona".freeze

  # ⚠️ The instance ties the scope to the token that it gives. Thus a change here needs a new
  # registration and a new authorization, and the owner must connect the account again.
  # ⚠️ `write:media` is for the photos of the Social page. A token from before it gets a 403
  # from the media upload, and `#post!` then asks the owner to connect again.
  SCOPES = "read:accounts write:statuses write:media".freeze

  # A plain hostname, with at least one dot and no port and no path.
  INSTANCE_PATTERN = /\A[a-z0-9][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\z/

  # Who can see a post. ⚠️ "private" is the followers and each person that the post mentions.
  VISIBILITIES = %w[public unlisted private].freeze
  DEFAULT_VISIBILITY = "public".freeze

  # Who can quote a post. ⚠️ The instance always uses "nobody" for a private post.
  QUOTE_POLICIES = %w[public followers nobody].freeze
  # The API version that added `quote_approval_policy`, in Mastodon 4.5.
  # @see https://docs.joinmastodon.org/methods/statuses/#create
  QUOTES_API_VERSION = 7
  # How long the API version of an instance stays in Redis.
  API_VERSION_TTL = 7.days

  # Each post is in English. This blog has one author and one language.
  LANGUAGE = "en".freeze

  # ⚠️ Mastodon counts a URL as URL_WEIGHT characters, whatever its true length, and the limit of a
  # default instance is 500. This class makes no length check of its own.
  # ⚠️ The Mastodon text of a draft can be longer than its Bluesky text: "@tony" becomes
  # "@tony@hachyderm.io" here. SocialDraftValidator#post_error checks this limit before it adds
  # the job. An instance with a lower limit refuses the post, and the job then runs again.
  URL_WEIGHT = 23
  DEFAULT_MAX_CHARACTERS = 500

  # The most photos in one status, on a default instance.
  MAX_MEDIA_ATTACHMENTS = 4

  # The most characters in the description (the alt text) of one photo.
  MAX_DESCRIPTION_CHARACTERS = 1500

  # The seconds that one photo upload can take.
  UPLOAD_TIMEOUT = 30

  # ⚠️ The instance can process a photo after it answers the upload (a 202), and it refuses a status
  # with a photo that is not processed. Thus `#upload_media` asks again this many times, 1 s apart.
  MEDIA_POLLS = 10

  # The seconds that each call to the instance can take. ⚠️ The registration, the token exchange,
  # and the revoke each run in a request with a 20-second rack-timeout, and the owner types the
  # hostname. A host that hangs must not give a 500, and must not stop `disconnect!` before its
  # clear.
  REQUEST_TIMEOUT = 10

  # How long the URL of a posted status stays in Redis, for a retry. ⚠️ It is longer than the
  # `retry_for` of ApplicationJob, thus each attempt of one job finds it.
  STATUS_TTL = 25.hours

  # Changes what the owner types into a bare hostname. It accepts a URL and a full handle:
  # "https://Mastodon.social/" and "@me@mastodon.social" both give "mastodon.social".
  # @param value [String, nil]
  # @return [String, nil] The hostname, or nil when the value cannot be one.
  def self.normalize_instance(value)
    host = value.to_s.strip.downcase.sub(%r{\Ahttps?://}, "").split("/").first.to_s.split("@").last.to_s
    host if host.match?(INSTANCE_PATTERN)
  end

  # @param credentials [MastodonCredentials::Credentials] What the store holds now.
  def initialize(credentials = MastodonCredentials.fetch)
    @credentials = credentials
  end

  # @return [Boolean] True if an account is connected now.
  def connected? = @credentials.usable?

  # @return [String, nil] The "@user@instance" name of the connected account.
  def handle = @credentials.handle

  # @return [String, nil] The name of the connected account, as the admin pages show it.
  def account_label = handle

  # Says if the instance has a setting for quotes. It reads Redis only.
  # @return [Boolean, nil] Nil when MastodonVersionJob did not ask the instance yet.
  def quote_policy?
    version = $redis.get(api_version_key)
    version && version.to_i >= QUOTES_API_VERSION
  end

  # Asks the instance for its API version and keeps it. An instance from before 4.3 gives none, and that
  # counts as 0.
  # @return [void]
  # @raise [ApplicationService::HttpError] When the instance does not answer.
  def refresh_api_version!
    return unless connected?

    instance = get_json!("https://#{@credentials.instance}/api/v2/instance", timeout: REQUEST_TIMEOUT)
    $redis.set(api_version_key, instance&.dig(:api_versions, :mastodon).to_i, ex: API_VERSION_TTL.to_i)
    nil
  end

  # Registers this app on the instance and stores the client that it gives.
  # @param instance [String] A bare hostname, from .normalize_instance.
  # @param redirect_uri [String] The callback URL of this app.
  # @return [Boolean] True if the instance gave a client id and a secret.
  def register!(instance:, redirect_uri:)
    safely(fallback: false, context: "Mastodon app registration") do
      client = post_json(
        "https://#{instance}/api/v1/apps",
        body: {
          client_name: CLIENT_NAME,
          redirect_uris: redirect_uri,
          scopes: SCOPES,
          website: ENV["SITE_URL"]
        },
        timeout: REQUEST_TIMEOUT
      )
      next false if client.blank? || client[:client_id].blank? || client[:client_secret].blank?

      MastodonCredentials.store_client(
        instance: instance,
        client_id: client[:client_id],
        client_secret: client[:client_secret],
        redirect_uri: redirect_uri
      )
      true
    end
  end

  # @param state [String] A value with no meaning. The callback compares it.
  # @return [String, nil] The authorization URL on the instance, or nil with no registration.
  def authorization_url(state)
    return unless @credentials.registered?

    query = {
      client_id: @credentials.client_id,
      redirect_uri: @credentials.redirect_uri,
      response_type: "code",
      scope: SCOPES,
      state: state
    }

    "https://#{@credentials.instance}/oauth/authorize?#{URI.encode_www_form(query)}"
  end

  # Changes the authorization code into an access token, and stores it with the name of the
  # account.
  #
  # ⚠️ It reads the account before it stores the token. A token that cannot read its own account
  # is not a connection.
  # @return [Boolean] True if the account is connected now.
  def connect!(code)
    return false unless @credentials.registered?

    safely(fallback: false, context: "Mastodon token exchange") do
      token = post_json(
        "https://#{@credentials.instance}/oauth/token",
        body: {
          grant_type: "authorization_code",
          code: code,
          client_id: @credentials.client_id,
          client_secret: @credentials.client_secret,
          redirect_uri: @credentials.redirect_uri,
          scope: SCOPES
        },
        timeout: REQUEST_TIMEOUT
      )
      access_token = token&.dig(:access_token)
      next false if access_token.blank?

      account = verify_credentials(access_token)
      next false if account.blank?

      MastodonCredentials.store_token(
        access_token: access_token,
        handle: "@#{account[:acct]}@#{@credentials.instance}"
      )
      true
    end
  end

  # Publishes one status.
  #
  # ⚠️ The URL goes in the TEXT here. Mastodon renders a link inline and makes its own preview
  # card from the og: tags of that page, thus this class needs no card.
  # ⚠️ Two things make a retry safe. `idempotency_key` goes in the `Idempotency-Key` header, which
  # the instance keeps for approximately an hour. The Sidekiq retries go on for 24 hours, thus
  # this method also keeps the status in Redis below that key, and a later attempt returns it.
  #
  # @param text [String] The body of the post.
  # @param url [String, nil] The link to add below the body.
  # @param idempotency_key [String, nil] A value that is the same for each attempt.
  # @param in_reply_to_id [String, nil] The id of the status above this one, for a thread.
  # @param photos [Array<Hash>] `[{ bytes:, alt: }, …]`, MAX_MEDIA_ATTACHMENTS at the most.
  # @param visibility [String] One of VISIBILITIES.
  # @param quote_policy [String, nil] One of QUOTE_POLICIES. Nil gives the default of the account.
  # @return [Hash] `{ "id" =>, "url" => }`. The next post of a thread names this one with the `id`.
  # @raise [PermanentError] When no account is connected, or when the post is
  #   empty or has too many photos. The job does not run again.
  # @raise [ApplicationService::HttpError, RuntimeError] At each other failure, thus
  #   MastodonPostJob does the work again.
  def post!(text:, url: nil, idempotency_key: nil, in_reply_to_id: nil, photos: [],
            visibility: DEFAULT_VISIBILITY, quote_policy: nil)
    raise PermanentError, "Mastodon is not connected" unless connected?
    if photos.length > MAX_MEDIA_ATTACHMENTS
      raise PermanentError, "Mastodon takes #{MAX_MEDIA_ATTACHMENTS} photos at the most"
    end

    status = SocialText.compose(text: text, url: url)
    raise PermanentError, "The post is empty" if status.blank? && photos.empty?

    posted = posted_status(idempotency_key)
    return posted if posted.present?

    body = { status: status, visibility: visibility, language: LANGUAGE }
    body[:quote_approval_policy] = quote_policy if quote_policy.present? && quote_policy? != false
    body[:in_reply_to_id] = in_reply_to_id if in_reply_to_id.present?
    # ⚠️ One failed upload raises, thus a post never goes out with a part of its photos.
    body[:media_ids] = photos.map { |photo| upload_media(photo) } if photos.any?

    headers = auth_headers
    headers["Idempotency-Key"] = idempotency_key if idempotency_key.present?

    response = post_json!(
      "https://#{@credentials.instance}/api/v1/statuses",
      body: body,
      headers: headers
    )
    # The keys are strings, thus this survives a round trip through the arguments of a Sidekiq job.
    result = {
      "id" => response&.dig(:id).presence&.to_s,
      "url" => response&.dig(:url).presence || "https://#{@credentials.instance}/"
    }
    remember_status(idempotency_key, result)
    result
  end

  # The length that this instance counts for a post.
  #
  # ⚠️ Mastodon counts a URL as URL_WEIGHT, whatever its true length. Thus this is not the length
  # of the composed status.
  # @param text [String, nil]
  # @param url [String, nil]
  # @return [Integer]
  def self.post_length(text:, url: nil)
    body = text.to_s.strip
    link = url.to_s.strip
    # Graphemes, as Bluesky counts: an emoji is one character to a reader and to an instance.
    return SocialText.graphemes(body) if link.blank?

    # The two newlines that #compose writes, and then the weight of the link.
    SocialText.graphemes(body) + 2 + URL_WEIGHT
  end

  # Tells the instance to forget the token, then removes the stored credentials.
  #
  # ⚠️ The local credentials go away whether the revoke works or not: the instance can be away.
  # The `ensure` makes that true for a rack-timeout as well, which `safely` does not catch.
  # @return [void]
  def disconnect!
    revoke! if @credentials.usable?
    nil
  ensure
    MastodonCredentials.clear
  end

  private

  # @return [Hash, nil] The account of the token, or nil if the instance refuses it.
  def verify_credentials(access_token)
    account = get_json(
      "https://#{@credentials.instance}/api/v1/accounts/verify_credentials",
      headers: { "Authorization" => "Bearer #{access_token}" },
      timeout: REQUEST_TIMEOUT
    )
    account if account.present? && account[:acct].present?
  end

  # @return [void]
  def revoke!
    safely(context: "Mastodon token revoke") do
      HTTParty.post(
        "https://#{@credentials.instance}/oauth/revoke",
        body: {
          client_id: @credentials.client_id,
          client_secret: @credentials.client_secret,
          token: @credentials.access_token
        },
        timeout: REQUEST_TIMEOUT
      )
    end
    nil
  end

  def auth_headers = { "Authorization" => "Bearer #{@credentials.access_token}" }

  # Uploads one photo with its alt text, and waits until the instance has processed it.
  # @param photo [Hash] `{ bytes:, alt: }`. The bytes are a JPEG.
  # @return [String] The id of the media attachment.
  # @raise [PermanentError] If the token has no `write:media` scope.
  # @raise [ApplicationService::HttpError, RuntimeError] At each other failure.
  # @see https://docs.joinmastodon.org/methods/media/#v2
  def upload_media(photo)
    media = Tempfile.create([ "photo", ".jpg" ], binmode: true) do |file|
      file.write(photo[:bytes])
      file.rewind
      post_json!(
        "https://#{@credentials.instance}/api/v2/media",
        body: { file: file, description: photo[:alt].to_s.strip[0, MAX_DESCRIPTION_CHARACTERS] },
        multipart: true,
        headers: auth_headers,
        timeout: UPLOAD_TIMEOUT
      )
    end
    id = media&.dig(:id).presence&.to_s
    raise "Mastodon gave no id for a photo" if id.blank?

    wait_for_media(id) if media[:url].blank?
    id
  rescue ApplicationService::HttpError => e
    raise unless [ 401, 403 ].include?(e.status.to_i)

    raise PermanentError,
          "Mastodon refused the photo upload. Connect Mastodon again to give this app the write:media scope"
  end

  # Asks for a media attachment until the instance has processed it. A 206 means "not yet".
  # @return [void]
  # @raise [RuntimeError] If the photo is not processed after MEDIA_POLLS attempts.
  def wait_for_media(id)
    MEDIA_POLLS.times do
      sleep 1
      response = HTTParty.get("https://#{@credentials.instance}/api/v1/media/#{id}",
                              headers: auth_headers, timeout: REQUEST_TIMEOUT)
      return if response.code == 200
    end
    raise "Mastodon did not process the photo #{id} in time"
  end

  # @return [String] The Redis key of the API version of this instance.
  def api_version_key = "mastodon:api-version:#{@credentials.instance}"

  # @param key [String, nil] The idempotency key.
  # @return [String] The Redis key that holds the status that one job posted.
  def status_key(key) = "mastodon:status:#{key}"

  # ⚠️ It keeps the **id** as well as the URL. A thread names the status above it by its id, thus a
  # second attempt of a job that already posted must give that id back and not only a URL.
  # @return [Hash, nil] What an earlier attempt of the same job posted.
  def posted_status(key)
    return if key.blank?

    raw = $redis.get(status_key(key)).presence
    return if raw.blank?

    parsed = JSON.parse(raw) rescue nil
    parsed if parsed.is_a?(Hash) && parsed["id"].present?
  end

  # @return [void]
  def remember_status(key, result)
    return if key.blank?

    $redis.set(status_key(key), result.to_json, ex: STATUS_TTL.to_i)
    nil
  end
end
