defmodule Courtside.Schema.Device do
  @moduledoc """
  A phone allowed to sync with one organization, and the hash of its token. Not
  synced. See `Courtside.Devices`.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "devices" do
    field :organization_id, :binary_id
    field :user_id, :binary_id
    field :name, :string
    field :token_hash, :binary, redact: true
    field :last_used_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
