defmodule Vigil.Alerts.Rule do
  @moduledoc """
  One alert rule: a condition on a metric, held for a number of seconds before
  it fires.

  The `for_seconds` window is what stops a single bad reading from paging
  somebody. A rule is matched against the stream whose metric it names, so the
  same rule applies to every device reporting that metric.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "alert_rules" do
    field :metric, :string
    field :comparator, :string, default: "gt"
    field :threshold, :float
    field :for_seconds, :integer, default: 60
    field :severity, :string, default: "warning"
    field :enabled, :boolean, default: true

    timestamps(type: :utc_datetime_usec)
  end

  @comparators ~w(gt gte lt lte)
  @severities ~w(info warning critical)

  def changeset(rule, attrs) do
    rule
    |> cast(attrs, [:metric, :comparator, :threshold, :for_seconds, :severity, :enabled])
    |> validate_required([:metric, :comparator, :threshold, :for_seconds, :severity])
    |> validate_inclusion(:comparator, @comparators)
    |> validate_inclusion(:severity, @severities)
    |> validate_number(:for_seconds, greater_than_or_equal_to: 0)
  end

  def comparators, do: @comparators
  def severities, do: @severities
end
