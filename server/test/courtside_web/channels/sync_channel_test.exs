defmodule CourtsideWeb.SyncChannelTest do
  use CourtsideWeb.ChannelCase, async: true

  import Courtside.SyncHelpers

  alias Courtside.Devices

  defp connect_as(org, name \\ "Coach's phone") do
    {_, token} = Devices.create!(org, name)
    connect(CourtsideWeb.SyncSocket, %{}, connect_info: %{auth_token: token})
  end

  test "a client joined to its organization's topic is poked after a push there" do
    org = org!()
    other = org!("Other High")
    {:ok, socket} = connect_as(org.org)

    {:ok, _, _socket} = subscribe_and_join(socket, CourtsideWeb.SyncChannel, "sync:" <> org.org)

    push!(other.org, "client-b", [{"player.put", player(other)}])
    refute_push "poke", _, 50

    push!(org.org, "client-a", [{"player.put", player(org)}])
    assert_push "poke", %{}
  end

  test "connecting needs a valid device token" do
    org = org!()
    {device, token} = Devices.create!(org.org, "Lost phone")
    :ok = Devices.revoke(device.id)

    assert :error = connect(CourtsideWeb.SyncSocket, %{})
    assert :error = connect(CourtsideWeb.SyncSocket, %{}, connect_info: %{auth_token: "nope"})
    assert :error = connect(CourtsideWeb.SyncSocket, %{}, connect_info: %{auth_token: token})
  end

  test "joining another organization's topic is refused" do
    org = org!()
    other = org!("Other High")
    {:ok, socket} = connect_as(org.org)

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket, CourtsideWeb.SyncChannel, "sync:" <> other.org)

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(socket, CourtsideWeb.SyncChannel, "sync:" <> uuid())
  end
end
