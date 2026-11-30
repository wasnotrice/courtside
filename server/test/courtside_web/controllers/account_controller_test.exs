defmodule CourtsideWeb.AccountControllerTest do
  use CourtsideWeb.ConnCase, async: true

  import Courtside.SyncHelpers

  alias Courtside.{Accounts, Devices}

  setup do
    org = org!()
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria O'Neil")
    :ok = Accounts.grant(maria, org.program, [:games])
    {phone, token} = Devices.create!(org.org, "Maria's phone", user: maria)
    {ipad, _} = Devices.create!(org.org, "Team iPad", user: maria)
    conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)
    %{org: org, maria: maria, phone: phone, ipad: ipad, conn: conn}
  end

  test "the account names the user and lists their devices, marking this one",
       %{conn: conn, phone: phone, ipad: ipad} do
    assert %{
             "user" => %{"name" => "Maria O'Neil", "email" => "maria@example.com"},
             "devices" => devices
           } =
             conn |> get(~p"/api/account") |> json_response(200)

    assert devices |> Enum.map(&{&1["id"], &1["name"], &1["current"]}) |> Enum.sort() ==
             Enum.sort([{phone.id, "Maria's phone", true}, {ipad.id, "Team iPad", false}])

    assert Enum.all?(devices, &is_binary(&1["last_used_at"]))
  end

  test "a user renames and revokes their own devices", %{conn: conn, ipad: ipad} do
    assert %{"name" => "Bench iPad"} =
             conn
             |> patch(~p"/api/devices/#{ipad.id}", %{name: " Bench iPad "})
             |> json_response(200)

    assert conn |> delete(~p"/api/devices/#{ipad.id}") |> response(204)

    assert [_only_this] =
             conn |> get(~p"/api/account") |> json_response(200) |> Map.fetch!("devices")
  end

  test "revoking this device signs it out at once", %{conn: conn, phone: phone} do
    assert conn |> delete(~p"/api/devices/#{phone.id}") |> response(204)
    assert conn |> get(~p"/api/account") |> json_response(401)
  end

  test "someone else's device can't be renamed or revoked", %{conn: conn, org: org} do
    {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
    :ok = Accounts.grant(ana, org.program, [:coach])
    {anas, _} = Devices.create!(org.org, "Ana's phone", user: ana)

    assert %{"error" => "That isn't one of your devices."} =
             conn |> patch(~p"/api/devices/#{anas.id}", %{name: "Mine"}) |> json_response(403)

    assert conn |> delete(~p"/api/devices/#{anas.id}") |> json_response(403)
    assert conn |> delete(~p"/api/devices/#{uuid()}") |> json_response(403)
  end

  test "a device without a user sees only itself", %{org: org} do
    {pilot, token} = Devices.create!(org.org, "Pilot phone")
    conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)

    pilot_id = pilot.id

    assert %{"user" => nil, "devices" => [%{"id" => ^pilot_id, "current" => true}]} =
             conn |> get(~p"/api/account") |> json_response(200)
  end

  test "a blank name is refused", %{conn: conn, ipad: ipad} do
    assert %{"error" => _} =
             conn |> patch(~p"/api/devices/#{ipad.id}", %{name: "  "}) |> json_response(400)
  end
end
