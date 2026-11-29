defmodule Courtside.Repo.Migrations.AddUsersAndRoles do
  use Ecto.Migration

  # Sign-in, step 1 (docs/games-plan.md, "Phase 4: sign-in"): people, their roles per
  # program, organization admins, and who made each change. Not synced.
  def change do
    # A person who signs in. Not tied to one organization: a user's organizations are
    # those of their programs (and the ones they administer). scope_id changes whenever
    # their access does, which makes their phones pull from scratch.
    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :text, null: false
      add :name, :text, null: false
      add :scope_id, :binary_id, null: false
      # The last invite email, and the first sign-in: an invite lets someone sign in for
      # 7 days after invited_at, until signed_in_at is set.
      add :invited_at, :utc_datetime
      add :signed_in_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])

    create table(:program_roles, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      add :program_id, references(:programs, type: :binary_id, on_delete: :delete_all),
        null: false

      add :role, :text, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:program_roles, [:user_id, :program_id, :role])
    create index(:program_roles, [:program_id])

    create constraint(:program_roles, :role_valid,
             check: "role IN ('admin', 'coach', 'games', 'practice')"
           )

    create table(:organization_admins, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      add :organization_id,
          references(:organizations, type: :binary_id, on_delete: :delete_all),
          null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:organization_admins, [:user_id, :organization_id])

    # Until launch, a device may have no user; it then has full access to its
    # organization, as in stage 1.
    alter table(:devices) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
    end

    alter table(:change_log) do
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
    end
  end
end
