# One Anthropic call with a structured output, or with a plain text answer. The services that make
# such a call share it: the lines of the activity description, the subject line and the abuse check
# of the contact form, and the alt text of a photo. They are different only in the env var that
# names their model, and in their token and timeout limits.
#
# ⚠️ Use `extend` for this module, and not `include`. Each caller is a `module_function` module,
# thus its own methods are singleton methods, and they cannot see the instance methods of a
# module that it includes.
#
# The module that uses this supplies `DEFAULT_MODEL`, `MAX_TOKENS`, and `TIMEOUT_SECONDS`, and also
# `anthropic_model_env`, which names the env var that replaces the model. A module whose call runs
# in a request also replaces `max_retries`.
module AnthropicStructuredOutput
  # The model declined the request (`stop_reason: refusal`), thus the answer has no JSON to parse.
  class Refusal < StandardError; end

  # The answer stopped before its end, for example at `max_tokens` or at
  # `schema_enforcement_failed`. Its JSON is not complete, or does not agree with the schema.
  class IncompleteAnswer < StandardError; end

  # The tokens that each call gets for the thinking, on top of the `MAX_TOKENS` of its answer.
  # ⚠️ The current models think on each request, and `max_tokens` is the limit of the thinking and
  # the answer together. Without this, the thinking can use the full budget and give no answer.
  THINKING_TOKENS = 1024

  # @return [Boolean] True if an API key is available. Each caller gives nil without one.
  def configured?
    ENV["ANTHROPIC_API_KEY"].present?
  end

  # ⚠️ The code does not write the name of the env var here. Thus a `grep ENV\[` of the app does not
  # find the `ANTHROPIC_*_MODEL` variables. They are in .env.example. Look for
  # `anthropic_model_env` when you compare the two.
  # @return [String] The model to call.
  def model
    ENV[anthropic_model_env].presence || self::DEFAULT_MODEL
  end

  # ⚠️ `TIMEOUT_SECONDS` is the limit of ONE attempt, and the SDK starts the time again for each
  # retry. Thus the longest call is `TIMEOUT_SECONDS` × (`max_retries` + 1), and more for the waits
  # between. A caller inside a request gives 0 here, because of the 20-second rack-timeout.
  # @return [Integer] The number of times that the SDK tries a failed call again.
  def max_retries
    Anthropic::Client::DEFAULT_MAX_RETRIES
  end

  # Makes an Anthropic call with a structured output. An answer that ends with `end_turn` is
  # correct JSON that agrees with the schema. Thus a caller does not need a check for plain text.
  # @param schema [Hash] The JSON schema that the response must agree with.
  # @param limits [Hash] A `timeout:` and a `max_retries:` in place of those of the module, for a
  #   call that one caller makes in a request.
  # @return [Hash] The parsed output, with symbol keys.
  # @raise [Refusal] If the model declined the request.
  # @raise [IncompleteAnswer] If the answer stopped before its end.
  def structured_call(system:, user:, schema:, limits: {})
    message = create_message(system: system, content: user,
                             output_config: { format: { type: :json_schema, schema: schema } }, limits: limits)
    raise Refusal, "#{model} declined the request" if message.stop_reason == :refusal
    # ⚠️ Do not parse such an answer. The abuse check would read a missing key as "not abusive".
    raise IncompleteAnswer, "#{model} stopped with #{message.stop_reason}" unless message.stop_reason == :end_turn

    JSON.parse(text_of(message).to_s, symbolize_names: true)
  end

  # Makes an Anthropic call whose answer is plain text.
  # @param content [String, Array<Hash>] The user message: words, or an array of content blocks,
  #   for example an image and a text.
  # @return [String, nil] The last text block, stripped, or nil with none.
  def text_call(system:, content:)
    text_of(create_message(system: system, content: content))&.strip.presence
  end

  private

  # @param message [Anthropic::Models::Message]
  # @return [String, nil] The last text block of the answer. An earlier one can hold JSON that is
  #   not complete, and a thinking block can come before it.
  def text_of(message)
    message.content.reverse.find { |block| block.type == :text }&.text
  end

  # One `messages.create`, with the limits of the caller.
  #
  # ⚠️ Do not add a `thinking` parameter. Most of the current models give a 400 when it turns the
  # thinking off. The low effort keeps the thinking short, and these short tasks need no more.
  # @param output_config [Hash] The structured output, or an empty hash for plain text.
  # @param limits [Hash] Refer to #structured_call.
  # @return [Anthropic::Models::Message]
  def create_message(system:, content:, output_config: {}, limits: {})
    anthropic_client.messages.create(
      model: model,
      max_tokens: self::MAX_TOKENS + THINKING_TOKENS,
      output_config: { effort: :low, **output_config },
      system_: system,
      messages: [ { role: "user", content: content } ],
      request_options: { timeout: self::TIMEOUT_SECONDS, max_retries: max_retries, **limits }
    )
  end

  # One client for all calls. A new client reads the key and makes the connection configuration
  # again.
  def anthropic_client
    @anthropic_client ||= Anthropic::Client.new(api_key: ENV["ANTHROPIC_API_KEY"])
  end
end
