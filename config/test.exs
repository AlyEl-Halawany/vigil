import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
# DATABASE_URL wins when it is set, which is how CI points at its own service.
# Without it, the local instance on 5433 is assumed.
database_url =
  System.get_env("DATABASE_URL") ||
    "postgres://postgres:postgres@localhost:5433/vigil_test#{System.get_env("MIX_TEST_PARTITION")}"

config :vigil, Vigil.Repo,
  url: database_url,
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :vigil, VigilWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "8oBIUCnZYf2UZWhtb+mu4q+2yGW6LpfxbDsc/W1XujRTR0nRAHeQ3otkdnrVL0uK",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
