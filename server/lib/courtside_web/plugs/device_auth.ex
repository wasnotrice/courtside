defmodule CourtsideWeb.Plugs.DeviceAuth do
  @moduledoc """
  Requires `Authorization: Bearer <device token>` and assigns the device, whose
  organization is the one the request works in. A missing, unknown, revoked or
  expired token, or one whose device has no user, is a 401; the phone keeps its queue
  and shows Sign in.
  """
  import Plug.Conn

  alias Courtside.Devices

  def init(opts), do: opts

  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, device} <- Devices.authenticate(token) do
      assign(conn, :device, device)
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> Phoenix.Controller.json(%{error: "Sign in on this phone."})
        |> halt()
    end
  end
end
