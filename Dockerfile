# syntax=docker/dockerfile:1
FROM node:24.15.0-bookworm-slim AS frontend
WORKDIR /build
COPY frontend/package.json frontend/package-lock.json frontend/
RUN npm --prefix frontend ci --no-audit --no-fund
COPY frontend/ frontend/
RUN npm --prefix frontend run build

FROM hexpm/elixir:1.19.5-erlang-28.5-debian-bookworm-20260610 AS release
ENV MIX_ENV=prod
WORKDIR /build
RUN apt-get update \
    && apt-get install --no-install-recommends -y build-essential ca-certificates git \
    && rm -rf /var/lib/apt/lists/*
COPY mix.exs mix.lock ./
COPY config/config.exs config/prod.exs config/
RUN mix local.hex --force && mix local.rebar --force \
    && mix deps.get --only prod --check-locked && mix deps.compile
COPY config/runtime.exs config/
COPY lib lib/
COPY priv/repo/migrations priv/repo/migrations/
COPY --from=frontend /build/priv/static priv/static
RUN mix release

FROM debian:bookworm-slim AS runtime
LABEL org.opencontainers.image.title="MDNote"
RUN apt-get update \
    && apt-get install --no-install-recommends -y ca-certificates curl libncurses6 libssl3 libstdc++6 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=release /build/_build/prod/rel/mdnote /app/
COPY --chmod=755 scripts/container-start.sh /app/bin/container-start
RUN install -d -m 0750 -o 10001 -g 10001 /app/data
ENV PHX_SERVER=true PORT=4000 DATA_DIR=/app/data DATABASE_PATH=/app/data/mdnote.db \
    RELEASE_DISTRIBUTION=none RELEASE_TMP=/tmp LANG=C.UTF-8 LC_ALL=C.UTF-8
USER 10001:10001
EXPOSE 4000
ENTRYPOINT ["/app/bin/container-start"]
