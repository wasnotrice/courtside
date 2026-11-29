defmodule Courtside.Schema.OrganizationAdmin do
  @moduledoc """
  A user who can create programs in an organization and is an admin of all of them.
  Not synced. See `Courtside.Accounts`.
  """
  use Ecto.Schema

  @primary_key false
  schema "organization_admins" do
    field :user_id, :binary_id
    field :organization_id, :binary_id
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
