defmodule CourtsideWeb.SyncSocket do
  @moduledoc """
  The socket pokes travel on. Connecting needs a device token, which the phone sends
  with the channels client's `authToken` option (in the WebSocket's protocol header, so
  it stays out of URLs and logs). The device is checked once, on connect: a revoked
  device's open socket keeps receiving pokes until it reconnects, but a poke carries
  no data, and its next pull is refused.
  """
  use Phoenix.Socket

  alias Courtside.Devices

  channel "sync:*", CourtsideWeb.SyncChannel

  @impl true
  def connect(_params, socket, %{auth_token: token}) when is_binary(token) do
    case Devices.authenticate(token) do
      {:ok, device} -> {:ok, assign(socket, :device, device)}
      :error -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(_socket), do: nil
end
