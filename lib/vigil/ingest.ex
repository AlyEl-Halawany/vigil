defmodule Vigil.Ingest do
  @moduledoc """
  The entry point for telemetry.

  One process per `(device_id, metric)` stream, started on demand and found
  through a registry. There is no global lock and no shared table on this path:
  the only coordination is the registry lookup, and the sample itself is handled
  inside the stream process.

  When a stream falls behind, its callers are told so for that stream only. The
  alternative, a shared queue that grows without limit, turns one slow device
  into an outage for every other device.
  """

  alias Vigil.Ingest.Stream

  @doc """
  Records one sample.

  Returns `:ok`, or `{:error, :overloaded}` when the stream's mailbox is over
  its limit. The caller decides what to do with that: the HTTP API answers 429
  for that device.
  """
  def ingest(device_id, metric, value, at \\ DateTime.utc_now()) when is_number(value) do
    with {:ok, pid, limit} <- ensure_stream({device_id, metric}) do
      Stream.push(pid, %{value: value, at: at}, limit)
    end
  end

  @doc "Returns the stream's counters and recent window, or `:error`."
  def stats(device_id, metric) do
    case Registry.lookup(Vigil.Ingest.Registry, {device_id, metric}) do
      [{pid, _}] -> Stream.stats(pid)
      [] -> :error
    end
  end

  @doc "Lists the streams currently running, for the dashboard."
  def streams do
    Registry.select(Vigil.Ingest.Registry, [{{:"$1", :"$2", :_}, [], [:"$1"]}])
  end

  # The registry value carries the stream's queue limit, so the hot path reads
  # the limit without asking the process. Asking it would double the round trips
  # and make the mailbox impossible to fill, which defeats the check.
  defp ensure_stream(key) do
    case Registry.lookup(Vigil.Ingest.Registry, key) do
      [{pid, %{max_queue: limit}}] ->
        {:ok, pid, limit}

      [{pid, _}] ->
        {:ok, pid, Stream.default_max_queue()}

      [] ->
        case DynamicSupervisor.start_child(Vigil.Ingest.StreamSupervisor, {Stream, key}) do
          {:ok, pid} ->
            [{^pid, %{max_queue: limit}}] = Registry.lookup(Vigil.Ingest.Registry, key)
            {:ok, pid, limit}

          {:error, {:already_started, pid}} ->
            {:ok, pid, Stream.default_max_queue()}

          other ->
            other
        end
    end
  end
end
