module ActivityDescription
  # The log lines of the description code, and the step that can fail without a stop of the full run.
  module Isolation
    # The start of each log line, for a grep.
    LOG_PREFIX = "Description:"

    private

    # Runs a step that can fail, and it catches each failure. Thus one source with a problem
    # removes only its own line, and not the full description.
    # ⚠️ It is not UpstreamIsolation#safely: it writes its log line with LOG_PREFIX, thus a search
    # of the log for one run finds each step that failed.
    # @param label [String] The name of the step, for the log line and for Bugsnag.
    # @param fallback [Object] The value to return when the block raises: nil for a line that goes
    #   away, or [] for a collection.
    def swallow(label, fallback: nil)
      yield
    rescue StandardError => e
      log_warn("#{label} failed: #{e.message}")
      ErrorReporter.report_upstream(e, service: "ActivityDescription", context: label)
      fallback
    end

    def log_info(message)
      Rails.logger.info("#{LOG_PREFIX} #{message}")
    end

    def log_warn(message)
      Rails.logger.warn("#{LOG_PREFIX} #{message}")
    end
  end
end
