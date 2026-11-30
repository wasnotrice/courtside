defmodule CourtsideWeb.AccountController do
  @moduledoc """
  The signed-in user's account: who they are and their devices, which they can rename
  and revoke. Revoking this phone's own device is how it signs out. Online only; none
  of this is synced.
  """
  use CourtsideWeb, :controller

  alias Courtside.{Accounts, Devices}

  def show(%{assigns: %{device: actor}} = conn, _params) do
    {user, devices} =
      case actor.user_id do
        nil -> {nil, [actor]}
        user_id -> {Accounts.get_user!(user_id), Devices.list_for_user(user_id)}
      end

    json(conn, %{
      user: user && %{name: user.name, email: user.email},
      devices: Enum.map(devices, &device_json(&1, actor))
    })
  end

  def rename(%{assigns: %{device: actor}} = conn, %{"id" => id, "name" => name})
      when is_binary(name) do
    with {:ok, device} <- manageable(id, actor),
         {:ok, device} <- Devices.rename(device, name) do
      json(conn, device_json(device, actor))
    else
      {:error, :blank} -> error(conn, :bad_request, "Give the device a name.")
      {:error, :forbidden} -> forbidden(conn)
    end
  end

  def rename(conn, _params), do: error(conn, :bad_request, "Send a name.")

  def revoke(%{assigns: %{device: actor}} = conn, %{"id" => id}) do
    case revocable(id, actor) do
      {:ok, device} ->
        # Already revoked by a request racing this one: just as gone.
        _ = Devices.revoke(device.id)
        send_resp(conn, :no_content, "")

      {:error, :forbidden} ->
        forbidden(conn)
    end
  end

  # Its owner, or an admin of someone it belongs to (Accounts.may_revoke?/2).
  defp revocable(id, actor) do
    with %{} = device <- Devices.get(id),
         true <- Courtside.Accounts.may_revoke?(actor, device) do
      {:ok, device}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp manageable(id, actor) do
    with %{} = device <- Devices.get(id),
         true <- Devices.manageable_by?(device, actor) do
      {:ok, device}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp device_json(device, actor) do
    %{
      id: device.id,
      name: device.name,
      last_used_at: device.last_used_at,
      current: device.id == actor.id
    }
  end

  defp forbidden(conn), do: error(conn, :forbidden, "That isn't one of your devices.")
  defp error(conn, status, message), do: conn |> put_status(status) |> json(%{error: message})
end
