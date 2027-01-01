# ⚠️ It does nothing, on purpose. A job of this name can still be in the queue or in the retries of Sidekiq
# for 24 hours after a deploy, and with no class here it would fail again and again.
class MapTilesetJob < ApplicationJob
  def perform(*) = nil
end
