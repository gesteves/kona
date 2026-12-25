require "net/http"

# Stops each real HTTP request of a spec.
#
# ⚠️ dotenv also loads the local `.env` in the test environment, and that file holds real keys. Thus
# a spec with an absent stub would call the real service, and its result would change with the
# network. HTTParty and URI.open both use Net::HTTP.
module NetworkGuard
  # ⚠️ This is not a StandardError, on purpose. The services rescue those and go on, and the spec
  # would then pass.
  class RealRequest < Exception; end # rubocop:disable Lint/InheritException

  def connect
    raise RealRequest, "This spec made a real request to #{address}. Stub it."
  end
end

Net::HTTP.prepend(NetworkGuard)
