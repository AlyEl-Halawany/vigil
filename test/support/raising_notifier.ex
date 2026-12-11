defmodule Vigil.RaisingNotifier do
  @moduledoc """
  A notifier that fails, to prove one bad notifier does not stop the others.
  """

  @behaviour Vigil.Alerts.Notifier

  @impl true
  def deliver(_alert), do: raise("pager is down")
end
