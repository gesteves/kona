# The parent of the jobs that get a new 60-day token of Meta each day (refer to config/sidekiq.yml).
# Each subclass gives its service in `#service`.
#
# ⚠️ These jobs are what keeps each connection. A token expires 60 days after the app got it, there is
# no refresh token, and an expired token is dead for all time: only a new authorization in the admin
# corrects that. Thus the app must refresh the token before that day, whether or not any code reads
# the account.
#
# ⚠️ A refresh that fails does NOT raise, on purpose. MetaAccount#refresh! already writes it to the log,
# sends it to Bugsnag, and records a 4xx for the Connected apps page. The next run of this job is
# the next attempt, and the window is 60 days wide. A raise would use the 24-hour retry of the
# parent class against an endpoint that refuses a token which is less than 24 hours old.
class MetaTokenRefreshJob < ApplicationJob
  def perform
    name = service.name
    case service.new.refresh!
    when :refreshed then Rails.logger.info("#{name} access token refreshed on schedule")
    when :too_soon  then Rails.logger.info("#{name} access token is too new to refresh; trying again tomorrow")
    when :busy      then Rails.logger.info("Another #{name} token refresh holds the lock; trying again tomorrow")
    when :failed    then Rails.logger.warn("Scheduled #{name} token refresh failed. Reconnect on the Connected apps page.")
    # ⚠️ Nothing can renew an expired token. This line is the only record of it in the log, and the
    # Connected apps page is the only other one.
    when :expired   then Rails.logger.warn("The #{name} access token expired and cannot be renewed. Reconnect on the Connected apps page.")
    end
  end

  private

  # @return [Class] A service that includes MetaAccount.
  def service = raise(NotImplementedError)
end
