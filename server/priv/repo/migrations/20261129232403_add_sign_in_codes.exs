defmodule Courtside.Repo.Migrations.AddSignInCodes do
  use Ecto.Migration

  # Sign-in, step 2 (docs/games-plan.md, "Signing in"): the six-digit codes emailed to
  # users. Only a keyed hash is stored. Rows are kept for a day, to count codes per
  # email per hour, then deleted.
  def change do
    create table(:sign_in_codes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :text, null: false
      add :code_hash, :binary, null: false
      add :expires_at, :utc_datetime, null: false
      add :attempts, :integer, null: false, default: 0
      add :used_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:sign_in_codes, [:email, :inserted_at])
  end
end
