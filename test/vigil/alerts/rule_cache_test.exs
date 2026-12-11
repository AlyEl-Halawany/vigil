defmodule Vigil.Alerts.RuleCacheTest do
  use Vigil.DataCase, async: false

  alias Vigil.Alerts.Rule
  alias Vigil.Alerts.RuleCache
  alias Vigil.Repo

  setup do
    Repo.delete_all(Rule)
    RuleCache.reload()
    :ok
  end

  test "loads enabled rules and ignores disabled ones" do
    insert("temperature", true)
    insert("pressure", false)
    RuleCache.reload()

    assert [%Rule{metric: "temperature"}] = RuleCache.all()
    assert [_] = RuleCache.rules_for({"any-device", "temperature"})
    assert [] = RuleCache.rules_for({"any-device", "pressure"})
  end

  test "a failed reload keeps the rules it already had" do
    insert("temperature", true)
    RuleCache.reload()
    assert [_] = RuleCache.all()

    # The table is gone, so the reload's query raises. The cache must not end up
    # empty: that is the state in which every stream stops alerting.
    Repo.query!("DROP TABLE alert_rules CASCADE")
    RuleCache.reload()

    assert [%Rule{metric: "temperature"}] = RuleCache.all()
  end

  defp insert(metric, enabled) do
    Repo.insert!(
      Rule.changeset(%Rule{}, %{
        metric: metric,
        comparator: "gt",
        threshold: "1",
        for_seconds: 0,
        severity: "warning",
        enabled: enabled
      })
    )
  end
end
