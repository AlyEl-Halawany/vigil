defmodule VigilWeb.DashboardLive do
  @moduledoc """
  The operator's view: what is streaming, what is firing, and the rules.

  Streams are polled once a second because their counters live inside their own
  processes and there is nothing to subscribe to. Alerts are pushed: the engine
  broadcasts on PubSub when one fires or resolves, so this page shows them
  without asking.
  """

  use VigilWeb, :live_view

  alias Vigil.Alerts
  alias Vigil.Alerts.Rule
  alias Vigil.Alerts.RuleCache
  alias Vigil.Ingest
  alias Vigil.Repo
  import Ecto.Query

  @tick 1_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Alerts.subscribe()
      schedule_tick()
    end

    {:ok,
     socket
     |> assign(:page_title, "Streams")
     |> assign(:stream_rows, stream_rows())
     |> assign(:alerts, recent_alerts())
     |> assign(:rules, RuleCache.all())
     |> assign(:form, to_form(Rule.changeset(%Rule{}, %{}), as: :rule))}
  end

  @impl true
  def handle_info(:tick, socket) do
    schedule_tick()
    {:noreply, assign(socket, :stream_rows, stream_rows())}
  end

  def handle_info({:alert, _alert}, socket) do
    {:noreply, assign(socket, :alerts, recent_alerts())}
  end

  @impl true
  def handle_event("save_rule", %{"rule" => params}, socket) do
    case Repo.insert(Rule.changeset(%Rule{}, params)) do
      {:ok, _rule} ->
        RuleCache.reload()

        {:noreply,
         socket
         |> put_flash(:info, "Rule saved.")
         |> assign(:rules, RuleCache.all())
         |> assign(:form, to_form(Rule.changeset(%Rule{}, %{}), as: :rule))}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :rule))}
    end
  end

  def handle_event("toggle_rule", %{"id" => id}, socket) do
    case Repo.get(Rule, id) do
      nil ->
        {:noreply, socket}

      rule ->
        rule |> Rule.changeset(%{enabled: !rule.enabled}) |> Repo.update()
        RuleCache.reload()
        {:noreply, assign(socket, :rules, RuleCache.all())}
    end
  end

  defp schedule_tick, do: Process.send_after(self(), :tick, @tick)

  defp stream_rows do
    Ingest.streams()
    |> Enum.map(fn {device_id, metric} ->
      case Ingest.stats(device_id, metric) do
        :error ->
          %{
            device_id: device_id,
            metric: metric,
            running: false,
            count: 0,
            dropped: 0,
            last_value: nil,
            last_seen_at: nil
          }

        stats ->
          %{
            device_id: device_id,
            metric: metric,
            running: true,
            count: stats.count,
            dropped: stats.dropped,
            last_value: stats.last_value,
            last_seen_at: stats.last_seen_at
          }
      end
    end)
    |> Enum.sort_by(& &1.device_id)
  end

  defp recent_alerts do
    Repo.all(from a in Alerts.Alert, order_by: [desc: a.fired_at], limit: 20)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="surface">
        <header class="bar">
          <div>
            <p class="micro">Vigil</p>
            <h1>Streams</h1>
          </div>
          <p class="micro">{length(@stream_rows)} running</p>
        </header>

        <section>
          <h2 class="micro">Device streams</h2>
          <table class="grid">
            <thead>
              <tr>
                <th>Device</th>
                <th>Metric</th>
                <th class="num">Samples</th>
                <th class="num">Dropped</th>
                <th class="num">Last value</th>
                <th>Last seen</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={stream <- @stream_rows}>
                <td class="mono">{stream.device_id}</td>
                <td>{stream.metric}</td>
                <td class="num mono">{stream.count}</td>
                <td class="num mono">{stream.dropped}</td>
                <td class="num mono">{stream.last_value}</td>
                <td class="mono muted">{format_time(stream.last_seen_at)}</td>
              </tr>
              <tr :if={@stream_rows == []}>
                <td colspan="6" class="muted">Nothing streaming. POST a sample to /api/ingest.</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section>
          <h2 class="micro">Alerts</h2>
          <table class="grid">
            <thead>
              <tr>
                <th>State</th>
                <th>Severity</th>
                <th>Device</th>
                <th>Metric</th>
                <th class="num">Value</th>
                <th>Fired</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={alert <- @alerts}>
                <td><span class={"pill " <> alert.state}>{alert.state}</span></td>
                <td>{alert.severity}</td>
                <td class="mono">{alert.device_id}</td>
                <td>{alert.metric}</td>
                <td class="num mono">{alert.value}</td>
                <td class="mono muted">{format_time(alert.fired_at)}</td>
              </tr>
              <tr :if={@alerts == []}>
                <td colspan="6" class="muted">No alerts yet.</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section>
          <h2 class="micro">Rules</h2>
          <table class="grid">
            <thead>
              <tr>
                <th>Metric</th>
                <th>Condition</th>
                <th class="num">For</th>
                <th>Severity</th>
                <th>Enabled</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={rule <- @rules}>
                <td>{rule.metric}</td>
                <td class="mono">{rule.comparator} {rule.threshold}</td>
                <td class="num mono">{rule.for_seconds}s</td>
                <td>{rule.severity}</td>
                <td>{if rule.enabled, do: "yes", else: "no"}</td>
                <td>
                  <button class="ghost" phx-click="toggle_rule" phx-value-id={rule.id}>
                    {if rule.enabled, do: "Disable", else: "Enable"}
                  </button>
                </td>
              </tr>
              <tr :if={@rules == []}>
                <td colspan="6" class="muted">No rules yet. Add one below.</td>
              </tr>
            </tbody>
          </table>

          <.form for={@form} phx-submit="save_rule" class="rule-form">
            <div class="field">
              <label class="micro">Metric</label>
              <.input field={@form[:metric]} type="text" placeholder="temperature" />
            </div>
            <div class="field">
              <label class="micro">Comparator</label>
              <.input field={@form[:comparator]} type="select" options={Rule.comparators()} />
            </div>
            <div class="field">
              <label class="micro">Threshold</label>
              <.input field={@form[:threshold]} type="number" step="any" />
            </div>
            <div class="field">
              <label class="micro">For (seconds)</label>
              <.input field={@form[:for_seconds]} type="number" />
            </div>
            <div class="field">
              <label class="micro">Severity</label>
              <.input field={@form[:severity]} type="select" options={Rule.severities()} />
            </div>
            <button type="submit" class="primary">Add rule</button>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp format_time(nil), do: "—"
  defp format_time(%DateTime{} = at), do: Calendar.strftime(at, "%H:%M:%S")
end
