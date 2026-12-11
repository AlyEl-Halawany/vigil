defmodule VigilWeb.DashboardLiveTest do
  use VigilWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Vigil.Alerts
  alias Vigil.Alerts.Rule
  alias Vigil.Alerts.RuleCache
  alias Vigil.Repo

  setup do
    # RuleCache is a separate process reading through its own connection, so the
    # test's sandbox transaction has to be visible to it.
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Repo.delete_all(Rule)
    RuleCache.reload()
    :ok
  end

  test "renders an empty surface", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ "Device streams"
    assert html =~ "Rules"
  end

  test "a rule added in the form is stored and enabled", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("form.rule-form", %{
        rule: %{
          metric: "temperature",
          comparator: "gt",
          threshold: "30",
          for_seconds: "5",
          severity: "critical"
        }
      })
      |> render_submit()

    assert html =~ "temperature"
    assert [rule] = RuleCache.all()
    assert rule.threshold == 30.0
    assert rule.enabled
  end

  test "a rule can be switched off, which reloads the cache", %{conn: conn} do
    {:ok, rule} =
      Repo.insert(
        Rule.changeset(%Rule{}, %{
          metric: "pressure",
          comparator: "lt",
          threshold: "1",
          for_seconds: 0,
          severity: "warning"
        })
      )

    RuleCache.reload()
    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "pressure"

    html = view |> element("button[phx-value-id='#{rule.id}']") |> render_click()

    assert Repo.get(Rule, rule.id).enabled == false
    assert html =~ "Enable"
  end

  test "an alert broadcast appears without a reload", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    {:ok, rule} =
      Repo.insert(
        Rule.changeset(%Rule{}, %{
          metric: "temperature",
          comparator: "gt",
          threshold: "30",
          for_seconds: 0,
          severity: "critical"
        })
      )

    alert =
      Repo.insert!(%Alerts.Alert{
        rule_id: rule.id,
        device_id: "device-live",
        metric: "temperature",
        value: 31.0,
        severity: "critical",
        state: "firing",
        fired_at: DateTime.utc_now()
      })

    Phoenix.PubSub.broadcast(Vigil.PubSub, "alerts", {:alert, alert})

    assert render(view) =~ "device-live"
  end
end
