defmodule Courtside.DevicesTest do
  use Courtside.DataCase, async: true

  alias Courtside.{Accounts, Devices, Organizations}

  setup do
    {:ok, user} = Accounts.create_user("maria@example.com", "Maria O'Neil")
    %{org: Organizations.create!("Test High").id, user: user}
  end

  test "a created device's token authenticates as that device", %{org: org, user: user} do
    {device, token} = Devices.create!(org, "Scorer's iPhone", user: user)

    assert {:ok, %{id: id, name: "Scorer's iPhone", organization_id: ^org}} =
             Devices.authenticate(token)

    assert id == device.id
  end

  test "a revoked device's token no longer authenticates", %{org: org, user: user} do
    {device, token} = Devices.create!(org, "Lost phone", user: user)
    {_, other_token} = Devices.create!(org, "Coach's phone", user: user)

    assert :ok = Devices.revoke(device.id)

    assert :error = Devices.authenticate(token)
    assert {:ok, %{name: "Coach's phone"}} = Devices.authenticate(other_token)
    assert {:error, :not_found} = Devices.revoke(device.id)
  end

  test "lists devices, and a revoked one is gone from the list", %{org: org, user: user} do
    {coach, _} = Devices.create!(org, "Coach's phone", user: user)
    {scorer, _} = Devices.create!(org, "Scorer iPhone", user: user)

    assert Enum.map(Devices.list(), & &1.name) |> Enum.sort() == [
             "Coach's phone",
             "Scorer iPhone"
           ]

    :ok = Devices.revoke(coach.id)
    assert [%{id: id}] = Devices.list()
    assert id == scorer.id
  end

  test "a device without a user doesn't authenticate and isn't active", %{org: org} do
    {pilot, token} = Devices.create!(org, "Pilot phone")

    assert :error = Devices.authenticate(token)
    refute Devices.active?(pilot.id)
  end

  test "an unknown token doesn't authenticate" do
    assert :error = Devices.authenticate("not-a-token")
  end

  test "a token unused for 365 days expires; each use keeps it alive", %{org: org, user: user} do
    {_, used} = Devices.create!(org, "Coach's phone", user: user)
    {_, unused} = Devices.create!(org, "Drawer phone", user: user)
    later = fn days -> DateTime.add(DateTime.utc_now(:second), days, :day) end

    assert {:ok, _} = Devices.authenticate(used, later.(200))
    assert {:ok, _} = Devices.authenticate(used, later.(400))
    assert :error = Devices.authenticate(unused, later.(366))
  end

  test "names are cut to 60 characters, at creation and on renaming", %{org: org, user: user} do
    long = String.duplicate("x", 70)
    {device, _} = Devices.create!(org, long, user: user)
    assert String.length(device.name) == 60
    assert {:ok, %{name: renamed}} = Devices.rename(device, long <> "y")
    assert String.length(renamed) == 60
    assert {:error, :blank} = Devices.rename(device, "   ")
  end
end
