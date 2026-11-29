defmodule CourtsideWeb.SyncChannel do
  @moduledoc """
  Pokes: after every push commits, each client connected to that organization's
  topic (`sync:<organization_id>`) is told to pull. A poke carries no data, so a
  missed poke only delays a client until its next periodic pull.
  """
  use CourtsideWeb, :channel

  # A device may join only its own organization's topic.
  @impl true
  def join("sync:" <> org, _payload, socket) do
    if org == socket.assigns.device.organization_id do
      Phoenix.PubSub.subscribe(Courtside.PubSub, Courtside.Sync.poke_topic(org))
      {:ok, socket}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  @impl true
  def handle_info(:poke, socket) do
    push(socket, "poke", %{})
    {:noreply, socket}
  end
end
