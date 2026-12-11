defmodule Vigil.Repo.Migrations.CreateAlerting do
  use Ecto.Migration

  def change do
    create table(:alert_rules) do
      add :metric, :string, null: false
      add :comparator, :string, null: false, default: "gt"
      add :threshold, :float, null: false
      add :for_seconds, :integer, null: false, default: 60
      add :severity, :string, null: false, default: "warning"
      add :enabled, :boolean, null: false, default: true

      timestamps(type: :utc_datetime_usec)
    end

    create index(:alert_rules, [:metric], where: "enabled")

    create table(:alerts) do
      add :rule_id, references(:alert_rules, on_delete: :delete_all), null: false
      add :device_id, :string, null: false
      add :metric, :string, null: false
      add :severity, :string, null: false
      add :value, :float
      add :state, :string, null: false, default: "firing"
      add :fired_at, :utc_datetime_usec, null: false
      add :resolved_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:alerts, [:device_id, :metric, :fired_at])
    create index(:alerts, [:state])
  end
end
