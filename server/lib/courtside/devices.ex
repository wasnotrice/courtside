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

  # The longest device name, in characters; longer names are cut.
  @max_name 60

  @doc """
  Creates a device in `organization_id` named `name`. Returns the device and its
  token, which exists nowhere else: show it once.

  Options: `:user`, the user it signs in as; `:token`, a fixed token, which only the
  dev seeds pass. A device without a user doesn't authenticate (`authenticate/2`):
  only the pilot's devices, from before sign-in, have none.
  """
  @spec create!(String.t(), String.t(), keyword()) :: {Device.t(), String.t()}
  def create!(organization_id, name, opts \\ []) do
    token = Keyword.get_lazy(opts, :token, &new_token/0)
    now = DateTime.utc_now(:second)

    device =
      Repo.insert!(%Device{
        organization_id: organization_id,
        user_id: opts[:user] && opts[:user].id,
        name: String.slice(name, 0, @max_name),
        token_hash: hash(token),
        last_used_at: now
      })

    {device, token}
  end

  @doc """
  The device whose token this is, unless it was revoked, went unused for
  #{@max_idle_days} days, or has no user (the pilot's devices, from before sign-in). Using
  a token keeps it alive: its last-used time is updated at most once an hour, so most
  requests don't write.
  """
  @spec authenticate(String.t(), DateTime.t()) :: {:ok, Device.t()} | :error
  def authenticate(token, now \\ DateTime.utc_now(:second)) when is_binary(token) do
    case Repo.get_by(Device, token_hash: hash(token)) do
      %Device{} = device ->
        if usable?(device, now), do: {:ok, touch(device, now)}, else: :error

      nil ->
        :error
    end
  end

  @doc """
  Whether the device's token still authenticates: it exists, has a user and hasn't
  expired. A client id whose device isn't active can be claimed by another device (see
  `Courtside.Sync`), which is how a phone signing in keeps a pilot device's queue.
  """
  @spec active?(String.t(), DateTime.t()) :: boolean()
  def active?(device_id, now \\ DateTime.utc_now(:second)) do
    case Repo.get(Device, device_id) do
      %Device{} = device -> usable?(device, now)
      nil -> false
    end
  end

  defp usable?(%Device{user_id: nil}, _now), do: false

  defp usable?(%Device{last_used_at: used}, now),
    do: not DateTime.before?(used, DateTime.add(now, -@max_idle_days, :day))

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

  @doc "The user's devices, oldest first."
  @spec list_for_user(String.t()) :: [Device.t()]
  def list_for_user(user_id),
    do:
      Repo.all(from d in Device, where: d.user_id == ^user_id, order_by: [d.inserted_at, d.name])

  @doc "The devices of everyone with a role in the program, each with its user, by name."
  @spec in_program(String.t()) :: [{Device.t(), Courtside.Schema.User.t()}]
  def in_program(program_id) do
    users =
      from r in Courtside.Schema.ProgramRole,
        where: r.program_id == ^program_id,
        select: r.user_id

    Repo.all(
      from d in Device,
        join: u in Courtside.Schema.User,
        on: u.id == d.user_id,
        where: d.user_id in subquery(users),
        order_by: [u.name, d.inserted_at],
        select: {d, u}
    )
  end

  @doc "The device with this id, or nil (also for an id that isn't a UUID)."
  @spec get(term()) :: Device.t() | nil
  def get(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(Device, uuid)
      :error -> nil
    end
  end

  @doc """
  Whether `device` is `actor`'s own (the device making the request): its user's.
  Owners rename and revoke their devices; admins can also revoke
  (`Courtside.Accounts.may_revoke?/2`).
  """
  @spec manageable_by?(Device.t(), Device.t()) :: boolean()
  def manageable_by?(%Device{} = device, %Device{} = actor),
    do: actor.user_id != nil and device.user_id == actor.user_id

  @doc "Renames a device. The name is trimmed; a blank one is refused."
  @spec rename(Device.t(), String.t()) :: {:ok, Device.t()} | {:error, :blank}
  def rename(%Device{} = device, name) when is_binary(name) do
    case String.trim(name) do
      "" ->
        {:error, :blank}

      name ->
        {:ok,
         device |> Ecto.Changeset.change(name: String.slice(name, 0, @max_name)) |> Repo.update!()}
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
