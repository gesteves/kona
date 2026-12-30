# Gets a new 60-day Threads token each day. Refer to MetaTokenRefreshJob.
class ThreadsTokenRefreshJob < MetaTokenRefreshJob
  private

  # @return [Class]
  def service = Threads
end
