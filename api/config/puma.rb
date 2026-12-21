# The configuration DSL of Puma. @see https://puma.io/puma/Puma/DSL.html
# One process, with RAILS_MAX_THREADS threads. There are no workers: the machine has one shared
# CPU and 512MB.
threads_count = ENV.fetch("RAILS_MAX_THREADS", 3)
threads threads_count, threads_count

port ENV.fetch("PORT", 3000)

# Puma refuses a body above this limit, and it does not write the body to the disk first.
# RequestBodyLimit then applies the smaller limit of each path.
require_relative "../lib/middleware/request_body_limit"
http_content_length_limit RequestBodyLimit::MAX_LIMIT

# This lets `bin/rails restart` restart Puma.
plugin :tmp_restart

pidfile ENV["PIDFILE"] if ENV["PIDFILE"]
