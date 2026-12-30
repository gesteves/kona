# Gets a new 60-day Instagram token each day. Refer to MetaTokenRefreshJob.
class InstagramTokenRefreshJob < MetaTokenRefreshJob
  private

  # @return [Class]
  def service = Instagram
end
