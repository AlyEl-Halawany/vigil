defmodule Vigil.TestNotifier do
  @moduledoc """
  A notifier that reports what it was handed, for tests.
  """

  @behaviour Vigil.Alerts.Notifier

  @impl true
  def deliver(alert) do
    case Application.get_env(:vigil, :test_notifier_pid) do
      nil -> :ok
      pid -> send(pid, {:delivered, alert})
    end

    :ok
  end
end
