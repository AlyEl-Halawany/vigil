defmodule Vigil.Repo do
  use Ecto.Repo,
    otp_app: :vigil,
    adapter: Ecto.Adapters.Postgres
end
