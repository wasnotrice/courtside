defmodule Courtside.Schema.SignInCode do
  @moduledoc "A six-digit sign-in code sent to an email. Not synced. See `Courtside.SignIn`."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "sign_in_codes" do
    field :email, :string
    field :code_hash, :binary, redact: true
    field :expires_at, :utc_datetime
    field :attempts, :integer, default: 0
    field :used_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
