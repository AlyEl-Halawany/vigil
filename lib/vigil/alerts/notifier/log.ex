defmodule Vigil.Alerts.Notifier.Log do
  @moduledoc """
  Writes an alert to the application log.

  This is the default notifier and the reference implementation: it shows where
  the seam is without pretending to be a pager. A real deployment swaps in a
  notifier that talks to whatever carries pages.
  """

  @behaviour Vigil.Alerts.Notifier

  require Logger

  @impl true
  def deliver(alert) do
    Logger.warning(
      "alert #{alert.state} device=#{alert.device_id} metric=#{alert.metric} " <>
        "value=#{alert.value} severity=#{alert.severity}"
    )
  end
end
