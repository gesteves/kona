require_relative "boot"

require "rails"
# Select the frameworks that you need:
require "active_model/railtie"
# require "active_job/railtie"
# require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"

# Require the gems in the Gemfile, and this includes each gem
# that you put in the :test, :development, or :production group.
Bundler.require(*Rails.groups)

# A Rack middleware, with a plain require: the autoload of lib/ is not active at this point, and
# `autoload_lib` below ignores this directory for that reason.
require_relative "../lib/middleware/request_body_limit"

module Backend
  class Application < Rails::Application
    # Set the default configuration values of the Rails version that made this app.
    config.load_defaults 8.1

    config.autoload_lib(ignore: %w[assets middleware tasks])

    # The Redis of the cache, the Sidekiq queues, and Rack::Attack. The three initializers that
    # connect read this one value, thus they cannot disagree about the default.
    config.x.redis_url = ENV["REDIS_URL"].presence || "redis://localhost:6379"

    # The test suite is in spec/, and not in test/.
    config.generators do |g|
      g.test_framework :rspec
    end

    # An error from the framework renders as plain text, and not as the default HTML page, because
    # most callers of this app are machines. The lambda finds the constant at request time, when the
    # autoload of lib/ is active.
    config.exceptions_app = ->(env) { PlainTextExceptions.call(env) }

    # Refuses a body that is too large.
    # ⚠️ It must stay before Rack::MethodOverride, which parses the body of each POST form. After it,
    # the app parses a large body from a stranger before this check refuses it.
    config.middleware.insert_before Rack::MethodOverride, RequestBodyLimit
  end
end
