defmodule Vigil.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  # rest_for_one: the components below depend on the ones above them. If the
  # rule cache dies, the streams that read it restart too; if the registry
  # dies, everything that looks processes up restarts.
  @impl true
  def start(_type, _args) do
    children = [
      VigilWeb.Telemetry,
      Vigil.Repo,
      {DNSCluster, query: Application.get_env(:vigil, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Vigil.PubSub},

      # How an ingest call finds the process for a stream without a lookup
      # table of its own.
      {Registry, keys: :unique, name: Vigil.Ingest.Registry},

      # Rules are loaded from the database before any stream evaluates a
      # sample. Under rest_for_one a crashed cache takes the streams with it,
      # and they come back with the rules already in place.
      Vigil.Alerts.RuleCache,

      # One child per stream, started on demand.
      {DynamicSupervisor, name: Vigil.Ingest.StreamSupervisor, strategy: :one_for_one},

      # Alert notification work, so a slow notifier never blocks a stream.
      {Task.Supervisor, name: Vigil.Alerts.TaskSupervisor},

      # Start to serve requests, typically the last entry
      VigilWeb.Endpoint
    ]

    opts = [strategy: :rest_for_one, name: Vigil.Supervisor]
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
