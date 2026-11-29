defmodule Courtside.Devices do
  @moduledoc """
  Device tokens: how a phone proves which organization it syncs with
  (docs/games-plan.md, "Device tokens, then sign-in").

  A token is random and opaque. The server keeps only its SHA-256, so the database
  can't be used to sign in. Every API request and socket connection looks the token
  up, so revoking (deleting the row) takes effect at once.
  """

  import Ecto.Query

  alias Courtside.Repo
  alias Courtside.Schema.Device

  # A token unused this long stops working. It never expires mid-season.
  @max_idle_days 365

  @doc """
  Creates a device in `organization_id` named `name`. Returns the device and its
  token, which exists nowhere else: show it once.

  Options: `:user`, the user it signs in as (until launch a device may have none, and
  then has full access); `:token`, a fixed token, which only the dev seeds pass.
  """
  @spec create!(String.t(), String.t(), keyword()) :: {Device.t(), String.t()}
  def create!(organization_id, name, opts \\ []) do
    token = Keyword.get_lazy(opts, :token, &new_token/0)
    now = DateTime.utc_now(:second)

    device =
      Repo.insert!(%Device{
        organization_id: organization_id,
        user_id: opts[:user] && opts[:user].id,
        name: name,
        token_hash: hash(token),
        last_used_at: now
      })

    {device, token}
  end

  @doc """
  The device whose token this is, unless it was revoked or went unused for
  #{@max_idle_days} days. Using a token keeps it alive: its last-used time is updated at most
  once an hour, so most requests don't write.
  """
  @spec authenticate(String.t(), DateTime.t()) :: {:ok, Device.t()} | :error
  def authenticate(token, now \\ DateTime.utc_now(:second)) when is_binary(token) do
    case Repo.get_by(Device, token_hash: hash(token)) do
      %Device{} = device ->
        if expired?(device, now), do: :error, else: {:ok, touch(device, now)}

      nil ->
        :error
    end
  end

  @doc """
  Whether the device exists and its token hasn't expired. A client id whose device
  isn't active can be claimed by another device (see `Courtside.Sync`).
  """
  @spec active?(String.t(), DateTime.t()) :: boolean()
  def active?(device_id, now \\ DateTime.utc_now(:second)) do
    case Repo.get(Device, device_id) do
      %Device{} = device -> not expired?(device, now)
      nil -> false
    end
  end

  defp expired?(%Device{last_used_at: used}, now),
    do: DateTime.before?(used, DateTime.add(now, -@max_idle_days, :day))

  @doc "Every device, oldest first."
  @spec list() :: [Device.t()]
  def list, do: Repo.all(from d in Device, order_by: [d.inserted_at, d.name])

  @doc "Revokes a device by deleting it. Its token stops working at once."
  @spec revoke(String.t()) :: :ok | {:error, :not_found}
  def revoke(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {1, _} <- Repo.delete_all(from d in Device, where: d.id == ^id) do
      :ok
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "Revokes every device the user has in the organization."
  @spec revoke_all(String.t(), String.t()) :: :ok
  def revoke_all(user_id, organization_id) do
    Repo.delete_all(
      from d in Device, where: d.user_id == ^user_id and d.organization_id == ^organization_id
    )

    :ok
  end

  defp touch(%Device{last_used_at: used} = device, now) do
    if DateTime.diff(now, used) >= 3600 do
      Repo.update_all(from(d in Device, where: d.id == ^device.id), set: [last_used_at: now])
      %{device | last_used_at: now}
    else
      device
    end
  end

  defp new_token, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp hash(token), do: :crypto.hash(:sha256, token)
end
