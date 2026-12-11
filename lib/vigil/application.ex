defmodule Vigil.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      VigilWeb.Telemetry,
      Vigil.Repo,
      {DNSCluster, query: Application.get_env(:vigil, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Vigil.PubSub},
      # Start a worker by calling: Vigil.Worker.start_link(arg)
      # {Vigil.Worker, arg},
      # Start to serve requests, typically the last entry
      VigilWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Vigil.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    VigilWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
