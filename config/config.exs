# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :vigil,
  ecto_repos: [Vigil.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
# Where alerts go once they are recorded. The engine calls every notifier in a
# task under Vigil.Alerts.TaskSupervisor, so a slow one cannot stall a stream.
config :vigil, Vigil.Alerts, notifiers: [Vigil.Alerts.Notifier.Log]

config :vigil, VigilWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: VigilWeb.ErrorHTML, json: VigilWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Vigil.PubSub,
  live_view: [signing_salt: "8uR7Wzil"]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  vigil: [
    args:
      ~w(js/app.js css/app.css --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
