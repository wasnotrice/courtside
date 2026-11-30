defmodule Courtside.DevicesTest do
  use Courtside.DataCase, async: true

  alias Courtside.{Devices, Organizations}

  setup do
    %{org: Organizations.create!("Test High").id}
  end

  test "a created device's token authenticates as that device", %{org: org} do
    {device, token} = Devices.create!(org, "Scorer's iPhone")

    assert {:ok, %{id: id, name: "Scorer's iPhone", organization_id: ^org}} =
             Devices.authenticate(token)

    assert id == device.id
  end

  test "a revoked device's token no longer authenticates", %{org: org} do
    {device, token} = Devices.create!(org, "Lost phone")
    {_, other_token} = Devices.create!(org, "Coach's phone")

    assert :ok = Devices.revoke(device.id)

    assert :error = Devices.authenticate(token)
    assert {:ok, %{name: "Coach's phone"}} = Devices.authenticate(other_token)
    assert {:error, :not_found} = Devices.revoke(device.id)
  end

  test "lists devices, and a revoked one is gone from the list", %{org: org} do
    {coach, _} = Devices.create!(org, "Coach's phone")
    {scorer, _} = Devices.create!(org, "Scorer iPhone")

    assert Enum.map(Devices.list(), & &1.name) |> Enum.sort() == [
             "Coach's phone",
             "Scorer iPhone"
           ]

    :ok = Devices.revoke(coach.id)
    assert [%{id: id}] = Devices.list()
    assert id == scorer.id
  end

  test "an unknown token doesn't authenticate" do
    assert :error = Devices.authenticate("not-a-token")
  end

  test "a token unused for 365 days expires; each use keeps it alive", %{org: org} do
    {_, used} = Devices.create!(org, "Coach's phone")
    {_, unused} = Devices.create!(org, "Drawer phone")
    later = fn days -> DateTime.add(DateTime.utc_now(:second), days, :day) end

    assert {:ok, _} = Devices.authenticate(used, later.(200))
    assert {:ok, _} = Devices.authenticate(used, later.(400))
    assert :error = Devices.authenticate(unused, later.(366))
  end

  test "names are cut to 60 characters, at creation and on renaming", %{org: org} do
    long = String.duplicate("x", 70)
    {device, _} = Devices.create!(org, long)
    assert String.length(device.name) == 60
    assert {:ok, %{name: renamed}} = Devices.rename(device, long <> "y")
    assert String.length(renamed) == 60
    assert {:error, :blank} = Devices.rename(device, "   ")
  end
end
