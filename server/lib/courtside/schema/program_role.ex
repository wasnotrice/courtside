defmodule Courtside.Schema.ProgramRole do
  @moduledoc "One role a user holds in one program. Not synced. See `Courtside.Accounts`."
  use Ecto.Schema

  @roles [:admin, :coach, :games, :practice]
  def roles, do: @roles

  @primary_key false
  schema "program_roles" do
    field :user_id, :binary_id
    field :program_id, :binary_id
    field :role, Ecto.Enum, values: @roles
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
