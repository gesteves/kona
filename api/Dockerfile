# syntax=docker/dockerfile:1
# Production Dockerfile for Fly.io (kona-api).
#
# Build the image locally with:
#   docker build -t kona-api --secret id=WEBAWESOME_NPM_TOKEN,env=WEBAWESOME_NPM_TOKEN .
# and run it with:
#   docker run -d -p 3000:3000 -e RAILS_MASTER_KEY=<value from config/master.key> --name kona-api kona-api
#
# ⚠️ The build needs WEBAWESOME_NPM_TOKEN — the admin UI's Web Awesome Pro package comes from a
# private registry. CI passes it with `flyctl deploy --build-secret`.

ARG RUBY_VERSION=4.0.10
# ⚠️ Keep this the same as .nvmrc. CI and local development read that file.
ARG NODE_VERSION=26

# Node comes from the official image rather than apt (Debian's is far too old) or a source build
# (minutes per deploy). Only the build stage borrows from it; the final image stays Ruby-only.
FROM docker.io/library/node:$NODE_VERSION-slim AS node

FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

# Rails app lives here
WORKDIR /rails

# Install base packages needed at runtime.
# ⚠️ libvips is the runtime of the ruby-vips gem, which renders the blurhash placeholders. It must
# be in THIS stage: the final stage is `FROM base` and copies only /rails from `build`.
# ⚠️ The package name is `libvips42t64`, and not `libvips42`. ruby:$RUBY_VERSION-slim is Debian
# trixie, and the 64-bit time_t transition renamed it. On bookworm it is `libvips42`. A change of
# the base image can need a change here, and the build then fails at this line.
# ⚠️ jemalloc replaces glibc malloc through LD_PRELOAD. With glibc, the threads of Puma fragment
# the heap, and the RSS grows until the 512MB VM thrashes and stops. The symlink gives one path
# for each CPU architecture.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libyaml-0-2 libvips42t64 && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# The user that runs the app. It is in this stage because the layer does not change with the code.
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash

# Set production environment
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"


# Throw-away build stage to reduce size of final image
FROM base AS build

# Install packages needed to build gems
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# ⚠️ This borrows a binary built against the node image's glibc. Both images are Debian slim and
# track the same stable release, so they agree today — but if they ever diverge this is where it
# breaks, which is why the versions are asserted immediately rather than failing later inside
# `npm ci` with an error that looks nothing like its cause.
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && \
    node --version && npm --version

# Install application gems
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# vitest and jsdom are for CI only. This is an ENV because assets:precompile runs an npm install too.
ENV NPM_CONFIG_OMIT=dev

# Install JavaScript dependencies. .npmrc interpolates the token from the environment, so mounting
# it as a build secret keeps it out of the image and its layer history. Reading /run/secrets/…
# works on every BuildKit version, unlike the newer `env=` mount option.
COPY package.json package-lock.json .npmrc ./
RUN --mount=type=secret,id=WEBAWESOME_NPM_TOKEN \
    WEBAWESOME_NPM_TOKEN="$(cat /run/secrets/WEBAWESOME_NPM_TOKEN)" npm ci

# Copy application code
COPY . .

# Precompile bootsnap cache for app code so it ships in the image
RUN bundle exec bootsnap precompile app/ lib/

# Build the admin bundle (jsbundling-rails runs `npm run build`) and fingerprint it into
# public/assets. SECRET_KEY_BASE_DUMMY is required because .dockerignore excludes config/master.key.
#
# ⚠️ node_modules must go here, before the final stage copies /rails wholesale. Left behind it
# ships ~100MB of build-only dependencies to a 512MB shared-cpu VM with a documented OOM history.
#
# ⚠️ The app user owns `log` and `tmp` only, thus the app cannot change its own code. The `chown` is
# here because COPY --from keeps the owner of each file. In the final stage it adds seconds to each
# deploy.
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile && \
    rm -rf node_modules && \
    chown -R rails:rails log tmp


# Final stage for app image
FROM base

# Copy built artifacts: gems, application
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

USER 1000:1000

# Start the server by default; this can be overwritten at runtime
EXPOSE 3000
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]
