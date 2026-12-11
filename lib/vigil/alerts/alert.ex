defmodule Vigil.Alerts.Alert do
  @moduledoc """
  A firing or resolved alert.

  An alert is the record of a rule having held on a stream. It is written once
  when it fires and once when it resolves, so the history of an incident is a
  pair of rows rather than a mutable flag.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "alerts" do
    field :rule_id, :id
    field :device_id, :string
    field :metric, :string
    field :severity, :string
    field :value, :float
    field :state, :string, default: "firing"
    field :fired_at, :utc_datetime_usec
    field :resolved_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(alert, attrs) do
    alert
    |> cast(attrs, [
      :rule_id,
      :device_id,
      :metric,
      :severity,
      :value,
      :state,
      :fired_at,
      :resolved_at
    ])
    |> validate_required([:rule_id, :device_id, :metric, :severity, :state, :fired_at])
    |> foreign_key_constraint(:rule_id)
  end
end
