defmodule Courtside.Schema.User do
  @moduledoc """
  A person who signs in: a coach, a scorer, an athletic director. Not synced. See
  `Courtside.Accounts`.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "users" do
    field :email, :string
    field :name, :string
    field :scope_id, :binary_id
    field :invited_at, :utc_datetime
    field :signed_in_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
