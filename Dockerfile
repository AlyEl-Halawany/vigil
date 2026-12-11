# Not exercised in the environment this was written in; see "Not verified here"
# in the README.
FROM hexpm/elixir:1.18.3-erlang-27.2-debian-bookworm-20241223-slim AS build

RUN apt-get update -y && apt-get install -y build-essential git curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV MIX_ENV=prod

RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod
RUN mix deps.compile

COPY config config
COPY lib lib
COPY priv priv
COPY assets assets

RUN mix assets.setup && mix assets.build && mix compile
RUN mix release

FROM debian:bookworm-slim AS app

RUN apt-get update -y && apt-get install -y libstdc++6 openssl libncurses6 locales ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_ALL=en_US.UTF-8

WORKDIR /app
COPY --from=build /app/_build/prod/rel/vigil ./

EXPOSE 4000
CMD ["/app/bin/vigil", "start"]
