defmodule Vigil.Alerts.NotifierTest do
  use Vigil.DataCase, async: false

  alias Vigil.Alerts
  alias Vigil.Alerts.Rule
  alias Vigil.Repo

  setup do
    previous = Application.get_env(:vigil, Alerts)
    Application.put_env(:vigil, Alerts, notifiers: [Vigil.TestNotifier])
    Application.put_env(:vigil, :test_notifier_pid, self())

    on_exit(fn ->
      Application.put_env(:vigil, Alerts, previous)
      Application.delete_env(:vigil, :test_notifier_pid)
    end)

    Repo.delete_all(Rule)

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

    %{rule: rule}
  end

  test "a fired alert reaches every configured notifier", %{rule: rule} do
    alert = Alerts.emit(rule, {"device-1", "temperature"}, %{value: 31.0, at: DateTime.utc_now()})

    assert_receive {:delivered, delivered}, 1_000
    assert delivered.id == alert.id
    assert delivered.state == "firing"
  end

  test "a notifier that raises does not stop the engine", %{rule: rule} do
    Application.put_env(:vigil, Alerts, notifiers: [Vigil.RaisingNotifier, Vigil.TestNotifier])

    assert Alerts.emit(rule, {"device-2", "temperature"}, %{value: 99.0, at: DateTime.utc_now()})
    assert_receive {:delivered, _}, 1_000
  end

  test "resolving an alert is delivered too", %{rule: rule} do
    Alerts.emit(rule, {"device-3", "temperature"}, %{value: 31.0, at: DateTime.utc_now()})
    assert_receive {:delivered, %{state: "firing"}}, 1_000

    Alerts.resolve(rule, {"device-3", "temperature"})
    assert_receive {:delivered, %{state: "resolved"}}, 1_000
  end
end
