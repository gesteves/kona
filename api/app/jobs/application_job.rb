# The base class of each background job. This app uses Sidekiq directly, and not ActiveJob, which
# stays off in application.rb. You can do each job more than one time, and each job takes plain
# JSON values as its arguments. Thus the shared `retry_for: 24.hours` is safe: Sidekiq waits
# between two attempts, then puts a job in the Dead set 24 hours after its first failure. It does
# not count the attempts.
class ApplicationJob
  include Sidekiq::Job

  # The lock of each job that makes an image.
  # ⚠️ One render at a time. A render adds as much as 180MB for a moment, and the worker is a 512MB VM
  # that runs five jobs at the same time.
  RENDER_LOCK = Mutex.new

  sidekiq_options retry_for: 24.hours

  sidekiq_retry_in do |_count, exception|
    case exception
    when PermanentError then :kill
    # The PDS said when it takes writes again. Thus the job waits that long, and it does not use
    # its 24-hour budget against a limit that is still there.
    when AtProto::RateLimitedError then exception.retry_after
    end
  end
end
