defmodule Courtside.Repo.Migrations.AddDevices do
  use Ecto.Migration

  # A phone's long-lived token (docs/games-plan.md, "Device tokens, then sign-in").
  # Only the token's SHA-256 is stored. Revoking deletes the row.
  def change do
    create table(:devices, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :organization_id, references(:organizations, type: :binary_id, on_delete: :delete_all),
        null: false

      add :name, :text, null: false
      add :token_hash, :binary, null: false
      add :last_used_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:devices, [:token_hash])

    # A client id belongs to the device that first used it. When that device is
    # revoked, the next device to use the client id claims it, so a phone given a
    # new token keeps its queue.
    alter table(:clients) do
      add :device_id, references(:devices, type: :binary_id, on_delete: :nilify_all)
    end
  end
end
