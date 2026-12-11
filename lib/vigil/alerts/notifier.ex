defmodule Vigil.Alerts.Notifier do
  @moduledoc """
  Where an alert goes once it has been recorded.

  A notifier is deliberately small: it takes one alert and returns `:ok` or an
  error. Everything hard about delivery (retries, ordering, a slow endpoint) is
  the notifier's problem, not the stream's, because a stream that blocks on a
  webhook stops measuring. The engine hands each alert to a task under
  `Vigil.Alerts.TaskSupervisor` and moves on.

  Implementations are listed in `config :vigil, Vigil.Alerts, notifiers: [...]`.
  The engine calls every one of them for every alert; one raising does not stop
  the others.
  """

  @callback deliver(alert :: Vigil.Alerts.Alert.t()) :: :ok | {:error, term()}
end
