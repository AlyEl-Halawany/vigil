defmodule Vigil.Alerts do
  @moduledoc """
  Firing and resolving alerts.

  An alert is written to PostgreSQL once when it fires and once when it
  resolves, and broadcast on the PubSub topic for its device so a LiveView shows
  it without polling. Delivery to a notifier is a separate task under a
  `Task.Supervisor`: a slow webhook must not hold up the stream that detected
  the breach.
  """

  alias Vigil.Alerts.Alert
  alias Vigil.Repo

  require Logger

  @topic "alerts"

  def subscribe, do: Phoenix.PubSub.subscribe(Vigil.PubSub, @topic)

  def emit(rule, {device_id, metric}, sample) do
    attrs = %{
      rule_id: rule.id,
      device_id: device_id,
      metric: metric,
      severity: rule.severity,
      value: sample.value,
      state: "firing",
      fired_at: sample.at
    }

    case Repo.insert(Alert.changeset(%Alert{}, attrs)) do
      {:ok, alert} ->
        broadcast(alert)
        dispatch(alert)
        alert

      {:error, changeset} ->
        Logger.error("could not record alert: #{inspect(changeset.errors)}")
        nil
    end
  end

  def resolve(rule, {device_id, metric}) do
    import Ecto.Query

    from(a in Alert,
      where:
        a.rule_id == ^rule.id and a.device_id == ^device_id and a.metric == ^metric and
          a.state == "firing"
    )
    |> Repo.all()
    |> Enum.each(fn alert ->
      alert
      |> Alert.changeset(%{state: "resolved", resolved_at: DateTime.utc_now()})
      |> Repo.update()
      |> case do
        {:ok, updated} ->
          broadcast(updated)
          dispatch(updated)

        {:error, changeset} ->
          Logger.error("could not resolve alert: #{inspect(changeset.errors)}")
      end
    end)
  end

  # Delivery runs under its own supervisor so a notifier that is slow, down or
  # raising cannot touch the stream that detected the breach. The task is
  # unsupervised on purpose: a failed page is logged, not retried into a queue
  # that grows while nobody is watching.
  defp dispatch(alert) do
    Task.Supervisor.start_child(Vigil.Alerts.TaskSupervisor, fn ->
      Enum.each(notifiers(), fn notifier ->
        try do
          notifier.deliver(alert)
        rescue
          error ->
            Logger.error(
              "notifier #{inspect(notifier)} failed for alert #{alert.id}: #{inspect(error)}"
            )
        end
      end)
    end)
  end

  defp notifiers do
    :vigil
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:notifiers, [Vigil.Alerts.Notifier.Log])
  end

  defp broadcast(alert) do
    Phoenix.PubSub.broadcast(Vigil.PubSub, @topic, {:alert, alert})
  end
end
