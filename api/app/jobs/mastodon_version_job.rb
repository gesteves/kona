# Asks the Mastodon instance of the connected account which version of the API it has, and keeps the
# answer. The Social page reads it, and a page load must not wait for the instance.
class MastodonVersionJob < ApplicationJob
  def perform = Mastodon.new.refresh_api_version!
end
