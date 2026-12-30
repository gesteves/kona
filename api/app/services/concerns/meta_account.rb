require "uri"

# The connection of one account of Meta: the OAuth2 authorization code flow and the life of its
# token. Threads and Instagram include it, and each one adds how it posts.
#
# An includer is an ApplicationService and declares:
# - `CREDENTIALS`: the store of the account, a class that includes MetaCredentials.
# - `ENV_PREFIX`: the prefix of the `_APP_ID` and `_APP_SECRET` environment variables.
# - `AUTHORIZE_URL`, `CODE_URL`, `GRAPH_URL`, `API_URL`, and `SCOPES`.
# - `GRANT_PREFIX`: the prefix of the grant types of Meta, for example "th".
# - `PROFILE_ID`: the field of `/me` that holds the id for a post.
# - `REFRESH_LOCK_KEY`: the Redis key of the refresh lock.
#
# ⚠️ A token of Meta expires after 60 days, and an expired one is dead for all time. There is no
# refresh token: only a refresh before that day extends it.
module MetaAccount
  # The seconds that one token refresh holds the lock. A refresh and a reconnect at the same time
  # would each write a token, and the second write resets the issue time of the first.
  REFRESH_LOCK_TTL = 60

  # The seconds that each call to Meta can take. ⚠️ `connect!` runs in the OAuth callback, which
  # has a 20-second rack-timeout.
  REQUEST_TIMEOUT = 10

  def initialize(credentials = self.class::CREDENTIALS.fetch)
    @app_id = ENV["#{self.class::ENV_PREFIX}_APP_ID"]
    @app_secret = ENV["#{self.class::ENV_PREFIX}_APP_SECRET"]
    @credentials = credentials
  end

  # @return [Boolean] True if the Meta app credentials are available.
  def configured? = @app_id.present? && @app_secret.present?

  # @return [Boolean] True if an account is connected now. ⚠️ A connected account can hold an
  #   expired token: read `#expired?` before you post.
  def connected? = configured? && @credentials.usable?

  # ⚠️ `connected?` stays true with an expired token, because the token is still in the store. Thus
  # the pages of the admin read this too.
  # @return [Boolean] True if the account is connected and its token passed its expiry time.
  def expired? = connected? && @credentials.expired?

  # @return [Boolean] True if the account can take a post now.
  def usable? = connected? && !@credentials.expired?

  # @return [Time, nil] The moment that the token expires.
  def expires_at = @credentials.expires_at

  # @return [String, nil] The name of the connected account, with no "@".
  def username = @credentials.username

  # @return [String, nil] The name of the connected account, as the admin pages show it.
  def account_label = ("@#{username}" if username.present?)

  # @return [Hash, nil] `{ code:, at: }` of the last refused refresh, or nil when the token is
  #   good.
  def refresh_error = @credentials.refresh_error

  # ⚠️ The caller gives the redirect URI from the request, thus it always names the admin host,
  # which is the only host that draws the callback route. The Meta dashboard must list that URL.
  # @param state [String] A value with no meaning. The callback compares it.
  # @param redirect_uri [String] The callback URL of this app.
  # @return [String, nil] The authorization URL, or nil with no app credentials.
  def authorization_url(state, redirect_uri:)
    return unless configured?

    query = {
      client_id: @app_id,
      redirect_uri: redirect_uri,
      scope: self.class::SCOPES,
      response_type: "code",
      state: state
    }

    "#{self.class::AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
  end

  # Changes the authorization code into a long-lived token, and stores it with the name of the
  # account. It makes three calls: the code gives a token of 1 hour, the exchange gives the token
  # of 60 days, and `/me` gives the name for the admin to show.
  # @param redirect_uri [String] The same value that the authorization used.
  # @return [Boolean] True if the account is connected now.
  def connect!(code, redirect_uri:)
    return false unless configured?

    safely(fallback: false, context: "#{self.class.name} token exchange") do
      short_lived = exchange_code(code, redirect_uri: redirect_uri)
      next false if short_lived.blank?

      long_lived = exchange_for_long_lived_token(short_lived[:access_token])
      next false if long_lived.blank?

      profile = get_profile(long_lived[:access_token])
      next false if profile.blank?

      self.class::CREDENTIALS.store_account(
        access_token: long_lived[:access_token],
        expires_in: long_lived[:expires_in],
        user_id: profile[self.class::PROFILE_ID],
        username: profile[:username]
      )
      true
    end
  end

  # Gets a new 60-day token, which replaces the one in the store. The token refresh job of the
  # app calls this each day.
  #
  # @return [Symbol] :refreshed when the token is new, :too_soon when Meta would refuse it because
  #   the token is less than 24 hours old, :skipped when no account is connected, :expired when the
  #   token is dead and only a new authorization corrects that, :busy when another refresh holds
  #   the lock, and :failed when the call did not work.
  def refresh!
    return :skipped unless connected?
    return :expired if @credentials.expired?
    return :too_soon unless @credentials.refreshable?
    # ⚠️ One refresh at a time. Refer to REFRESH_LOCK_TTL.
    return :busy unless $redis.set(self.class::REFRESH_LOCK_KEY, "1", nx: true, ex: REFRESH_LOCK_TTL)
    holding = true

    response = HTTParty.get(
      "#{self.class::GRAPH_URL}/refresh_access_token",
      query: { grant_type: "#{self.class::GRANT_PREFIX}_refresh_token", access_token: @credentials.access_token },
      timeout: REQUEST_TIMEOUT
    )

    unless response.success?
      Rails.logger.warn("Failed to refresh the #{self.class.name} token (HTTP #{response.code}).")
      report_upstream_error("HTTP #{response.code}", context: "#{self.class.name} token refresh", status: response.code)
      self.class::CREDENTIALS.record_refresh_error(response.code)
      return :failed
    end

    token = JSON.parse(response.body, symbolize_names: true)
    if token[:access_token].blank?
      # A 200 with no token is a failure that the Connected apps card would never show.
      report_upstream_error("#{self.class.name} gave no token", context: "#{self.class.name} token refresh", status: response.code)
      return :failed
    end

    self.class::CREDENTIALS.store_access_token(access_token: token[:access_token], expires_in: token[:expires_in])
    :refreshed
  rescue StandardError => e
    Rails.logger.error("Error refreshing the #{self.class.name} token: #{e}")
    report_upstream_error(e, context: "#{self.class.name} token refresh")
    :failed
  ensure
    # ⚠️ Only the holder removes the lock. `holding` is nil on the :busy path, and a test on
    # `defined?(response)` is true on each path, because the parser declares that local.
    $redis.del(self.class::REFRESH_LOCK_KEY) if holding
  end

  # Removes the stored token and the account.
  #
  # ⚠️ Meta gives no endpoint to revoke a token, thus this is a local removal only. The owner must
  # also remove the app in the settings of the account to end its access there.
  # @return [void]
  def disconnect!
    self.class::CREDENTIALS.clear
    nil
  end

  private

  # @return [Hash, nil] `{ access_token:, user_id: }` of the 1-hour token.
  def exchange_code(code, redirect_uri:)
    token = post_json(
      self.class::CODE_URL,
      body: {
        client_id: @app_id,
        client_secret: @app_secret,
        grant_type: "authorization_code",
        redirect_uri: redirect_uri,
        code: code
      },
      timeout: REQUEST_TIMEOUT
    )
    token if token.present? && token[:access_token].present?
  end

  # @return [Hash, nil] `{ access_token:, expires_in: }` of the 60-day token.
  def exchange_for_long_lived_token(short_lived_token)
    token = get_json(
      "#{self.class::GRAPH_URL}/access_token",
      query: {
        grant_type: "#{self.class::GRANT_PREFIX}_exchange_token",
        client_secret: @app_secret,
        access_token: short_lived_token
      },
      timeout: REQUEST_TIMEOUT
    )
    token if token.present? && token[:access_token].present?
  end

  # ⚠️ This runs before the code stores the token. A token that cannot read its own account is not
  # a connection, and the card must not show one.
  # @return [Hash, nil] The id, below PROFILE_ID, and the `username:`.
  def get_profile(access_token)
    profile = get_json(
      "#{self.class::API_URL}/me",
      query: { fields: "#{self.class::PROFILE_ID},username", access_token: access_token },
      timeout: REQUEST_TIMEOUT
    )
    profile if profile.present? && profile[:username].present? && profile[self.class::PROFILE_ID].present?
  end

  # The full error of Meta, for the log and for Bugsnag.
  #
  # ⚠️ It gives each field of that error, and not the message alone. The message of Meta is often
  # "An unknown error occurred", and the `code`, the `error_subcode`, and the `fbtrace_id` are the
  # things that a person can look up.
  # ⚠️ It parses the body itself, because `parse_json` reports an upstream error for a response
  # that failed, and this method already runs inside one.
  # @return [String]
  def error_message(response)
    parsed = JSON.parse(response.body.to_s, symbolize_names: true)
    error = parsed.is_a?(Hash) ? parsed[:error].to_h : {}
    parts = [ "HTTP #{response.code}" ]

    # ⚠️ Meta sometimes answers 500 with NO error object at all, and the fields below are then all
    # empty. The raw body is the only thing left to read, thus it goes in the message.
    return "HTTP #{response.code} body=#{response.body.to_s[0, 300].inspect}" if error.empty?

    parts << error[:message] if error[:message].present?
    parts << "type=#{error[:type]}" if error[:type].present?
    parts << "code=#{error[:code]}" if error[:code].present?
    parts << "subcode=#{error[:error_subcode]}" if error[:error_subcode].present?
    parts << "fbtrace_id=#{error[:fbtrace_id]}" if error[:fbtrace_id].present?
    parts.join(" ")
  rescue StandardError
    "HTTP #{response.code}"
  end
end
