# Waits for an image that the worker renders into Redis.
#
# ⚠️ The wait holds a Puma thread, and it must end before the 20-second rack-timeout.
module RenderWait
  # The seconds that a request waits, and the seconds between two checks.
  RENDER_WAIT = 12
  RENDER_CHECK = 0.1

  private

  # @param limit [Numeric] The most seconds to wait.
  # @param wanted [Proc] Gives false when no page waits for this image. ⚠️ Puma has three threads, and
  #   without this some fast edits would hold all of them, and the widgets of the public site would wait too.
  # @yieldreturn [String, Symbol, nil] The image, :failed, or nil when it is not there.
  # @return [String, Symbol, nil] The same, or nil when the worker gives no answer.
  def wait_for_render(limit: RENDER_WAIT, wanted: -> { true })
    deadline = monotonic + limit
    until (image = yield) || monotonic > deadline || !wanted.call
      sleep RENDER_CHECK
    end
    image
  end

  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
