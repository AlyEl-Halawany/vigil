defmodule Vigil.Alerts.RuleCache do
  @moduledoc """
  The rules, held in ETS so a stream can read them without a query or a call.

  Rules live in PostgreSQL, because a rule that a restart forgets is not a rule.
  This process loads them at start-up and reloads them when they change; the
  streams read the ETS table directly, which is why evaluating a sample costs no
  database work.

  The table is `:protected` and owned by this process. If it dies, the table
  goes with it and the supervisor starts a new one that reloads from the
  database, which is the recovery story: rules survive a crash because they were
  never only in memory.
  """

  use GenServer

  alias Vigil.Alerts.Rule
  alias Vigil.Repo
  import Ecto.Query

  @table :vigil_alert_rules

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @doc "Rules that apply to a stream's metric."
  def rules_for({_device_id, metric}) do
    case :ets.lookup(@table, metric) do
      [{^metric, rules}] -> rules
      [] -> []
    end
  rescue
    ArgumentError -> []
  end

  @doc "Reloads every rule from the database."
  def reload, do: GenServer.call(__MODULE__, :reload)

  @doc "All rules, for the dashboard."
  def all do
    :ets.tab2list(@table) |> Enum.flat_map(fn {_metric, rules} -> rules end)
  rescue
    ArgumentError -> []
  end

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
    {:ok, %{}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, state) do
    {:noreply, load(state)}
  end

  @impl true
  def handle_call(:reload, _from, state) do
    {:reply, :ok, load(state)}
  end

  # The new set is read before the old one is cleared. If the database is down
  # the previous rules stay in place: stale rules are better than none, because
  # a stream with no rules silently stops alerting.
  defp load(state) do
    case fetch() do
      {:ok, grouped} ->
        :ets.delete_all_objects(@table)
        Enum.each(grouped, fn {metric, rules} -> :ets.insert(@table, {metric, rules}) end)
        state

      :error ->
        state
    end
  end

  defp fetch do
    {:ok, Repo.all(from r in Rule, where: r.enabled) |> Enum.group_by(& &1.metric)}
  rescue
    # The database may not be up yet when the supervision tree starts. The
    # cache starts empty and is reloaded when it can be.
    _ -> :error
  end
end
