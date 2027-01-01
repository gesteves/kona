require "time"

# Presents one contact-form submission from the quarantine, on the Spam page. It shows the same fields
# as the notification email.
#
# ⚠️ Each string here is input from an attacker, and no code removes anything from it. This class
# never marks a value `html_safe`, and the view must render each value with a plain `<%= %>`.
class SpamMessagePresenter
  # The most characters of the body in the list. The styles then show two lines of them.
  PREVIEW_LIMIT = 200

  # `path` opens the message, and a DELETE to it removes the message.
  attr_reader :id, :name, :email, :message, :reason, :path, :not_spam_path

  # @param payload [Hash] One SpamQuarantine entry: "id", "name", "email", "message", "context",
  #   "reason", and "received_at".
  def initialize(payload:, path:, not_spam_path:)
    @id = payload["id"].to_s
    @name = payload["name"].to_s
    @email = payload["email"].to_s
    @message = payload["message"].to_s
    @context = payload["context"] || {}
    @received_at = payload["received_at"].to_s
    @reason = SpamQuarantine.reason_of(payload)
    @path = path
    @not_spam_path = not_spam_path
  end

  # @return [String, nil] The city, the region, and the country, joined, or nil if the proxy sent
  #   none of them.
  def location
    joined = [ @context["city"], @context["region"], @context["country"] ].reject(&:blank?).join(", ")
    joined.presence
  end

  # @return [String, nil] The visitor IP that the web proxy sent.
  def ip
    @context["ip"].presence
  end

  # @return [String, nil] The source port of the visitor, from a zone rule. Behind a carrier-grade
  #   NAT, the IP alone does not name one subscriber.
  def port
    @context["port"].presence
  end

  # @return [String, nil] The name of the network of the visitor IP, for example an ISP or a host.
  def network
    @context["network"].presence
  end

  # @return [String, nil] The visitor User-Agent that the web proxy sent.
  def user_agent
    @context["user_agent"].presence
  end

  # @return [String] The submission time in ISO 8601, for <wa-relative-time>.
  def received_at
    @received_at
  end

  # @return [String] The submission time for the details line, to the second, in the local zone and
  #   in UTC.
  def submitted_at
    SubmissionTime.format(@received_at)
  end

  # @return [String] The start of the body, on one line. The code cuts it between two words.
  def preview = @message.squish.truncate(PREVIEW_LIMIT, separator: " ")

  # @return [String] The DOM id of the delete-confirmation dialog of this message.
  def dialog_id
    "spam-delete-#{@id}"
  end
end
