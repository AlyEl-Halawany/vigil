defmodule Vigil.Ingest.Stream do
  @moduledoc """
  One process per device stream.

  A stream is a `(device_id, metric)` pair: the smallest unit that has to be
  ordered. Everything about it lives in this process, which is the point of
  putting it here rather than in a table:

    * samples arrive in the order the device sent them, because one process
      handles them one at a time;
    * a slow consumer cannot block another device, because there is no shared
      lock and no shared row;
    * a crashed stream takes only itself down, and its supervisor starts a new
      one with a clean state.

  The recent window is kept in memory on purpose. Raw telemetry is high volume
  and low value after a minute; what has to survive a restart is the rules and
  the alerts, and those live in PostgreSQL.
  """

  use GenServer, restart: :transient

  require Logger

  @window 120
  @default_max_queue 500

  defstruct [
    :key,
    :max_queue,
    samples: :queue.new(),
    count: 0,
    dropped: 0,
    last_value: nil,
    last_seen_at: nil,
    breaches: %{}
  ]

  def start_link(key) when is_tuple(key) and tuple_size(key) == 2 do
    start_link(%{key: key})
  end

  def start_link(%{key: key} = spec) do
    spec = registry_value(spec)

    GenServer.start_link(__MODULE__, spec,
      name: {:via, Registry, {Vigil.Ingest.Registry, key, spec}}
    )
  end

  def via({device_id, metric} = key) do
    {:via, Registry, {Vigil.Ingest.Registry, {device_id, metric}, key}}
  end

  @doc "The default queue limit for a stream."
  def default_max_queue, do: @default_max_queue

  @doc "The registry value for a stream: everything a caller needs before it sends."
  def registry_value(%{key: key} = spec) do
    %{key: key, max_queue: Map.get(spec, :max_queue, @default_max_queue)}
  end

  @doc """
  Adds one sample. Returns `{:error, :overloaded}` when the stream's mailbox is
  already longer than its limit, which is the back-pressure signal the ingest
  path turns into a 429 for that device only.
  """
  def push(pid, sample, limit, timeout \\ 5_000) do
    case queue_length(pid) do
      {:ok, length} when length > limit ->
        GenServer.cast(pid, {:drop, 1})
        {:error, :overloaded}

      _ ->
        GenServer.call(pid, {:sample, sample}, timeout)
    end
  end

  @doc "Returns a snapshot of the stream's counters and recent window."
  def stats(pid), do: GenServer.call(pid, :stats)

  defp queue_length(pid) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, length} -> {:ok, length}
      nil -> :error
    end
  end

  @impl true
  def init(%{key: key} = spec) do
    {:ok, %__MODULE__{key: key, max_queue: Map.get(spec, :max_queue, @default_max_queue)}}
  end

  @impl true
  def handle_call({:sample, sample}, _from, state) do
    state = %{
      state
      | samples: push_window(state.samples, sample),
        count: state.count + 1,
        last_value: sample.value,
        last_seen_at: sample.at
    }

    state = evaluate_rules(state, sample)
    {:reply, :ok, state}
  end

  def handle_call(:stats, _from, state) do
    {:reply,
     %{
       key: state.key,
       count: state.count,
       dropped: state.dropped,
       last_value: state.last_value,
       last_seen_at: state.last_seen_at,
       window: :queue.to_list(state.samples),
       breaches: state.breaches
     }, state}
  end

  @impl true
  def handle_cast({:drop, n}, state) do
    {:noreply, %{state | dropped: state.dropped + n}}
  end

  # A rule is in breach for as long as the condition holds. An alert fires when
  # the breach has lasted the rule's `for` window, and resolves when the
  # condition stops holding. This is deliberately per stream process: the
  # timer is that process's own state, so it cannot be shared, raced or lost by
  # another device's traffic.
  defp evaluate_rules(state, sample) do
    do_evaluate_rules(state, sample)
  rescue
    error ->
      # A telemetry stream must not die because alerting is unavailable. The
      # window and the breach timers survive; the alert that could not be
      # recorded is logged and will fire again on the next breaching sample,
      # because the breach is still open.
      Logger.error("rule evaluation failed: #{Exception.message(error)}")
      state
  end

  defp do_evaluate_rules(state, sample) do
    rules = Vigil.Alerts.RuleCache.rules_for(state.key)

    Enum.reduce(rules, state, fn rule, acc ->
      breached? = breaches?(rule, sample.value)

      case {breached?, Map.get(acc.breaches, rule.id)} do
        {true, nil} when rule.for_seconds == 0 ->
          # No window to wait out: the reading itself is the alert.
          Vigil.Alerts.emit(rule, state.key, sample)
          put_in(acc.breaches[rule.id], %{since: sample.at, fired: true})

        {true, nil} ->
          put_in(acc.breaches[rule.id], %{since: sample.at, fired: false})

        {true, %{since: since, fired: false}} ->
          if DateTime.diff(sample.at, since, :second) >= rule.for_seconds do
            Vigil.Alerts.emit(rule, state.key, sample)
            put_in(acc.breaches[rule.id], %{since: since, fired: true})
          else
            acc
          end

        {false, %{fired: true}} ->
          Vigil.Alerts.resolve(rule, state.key)
          put_in(acc.breaches[rule.id], nil)

        {false, _} ->
          put_in(acc.breaches[rule.id], nil)

        _ ->
          acc
      end
    end)
  end

  defp breaches?(%{comparator: "gt", threshold: t}, value), do: value > t
  defp breaches?(%{comparator: "gte", threshold: t}, value), do: value >= t
  defp breaches?(%{comparator: "lt", threshold: t}, value), do: value < t
  defp breaches?(%{comparator: "lte", threshold: t}, value), do: value <= t
  defp breaches?(_rule, _value), do: false

  defp push_window(queue, sample) do
    queue = :queue.in(sample, queue)

    if :queue.len(queue) > @window do
      {_, queue} = :queue.out(queue)
      queue
    else
      queue
    end
  end
end
