defmodule CourtsideWeb.PeopleControllerTest do
  # Not async: two tests turn email off app-wide.
  use CourtsideWeb.ConnCase, async: false

  import Courtside.SyncHelpers
  import Courtside.SignInHelpers

  alias Courtside.{Accounts, Devices}

  setup do
    org = org!()
    {:ok, coach} = Accounts.create_user("coach@example.com", "Coach Kim")
    :ok = Accounts.grant(coach, org.program, [:admin, :coach])
    %{org: org, coach: coach, conn: conn_for(org.org, coach)}
  end

  defp conn_for(org, user) do
    {_, token} = Devices.create!(org, "#{user.name}'s phone", user: user)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  defp people(conn, program),
    do:
      conn
      |> get(~p"/api/programs/#{program}/people")
      |> json_response(200)
      |> Map.fetch!("people")

  test "an admin invites someone, changes their roles, resends, and removes them",
       %{conn: conn, org: org} do
    assert %{
             "person" => %{
               "id" => id,
               "name" => "Maria",
               "roles" => ["games"],
               "status" => "invited"
             },
             "emailed" => true
           } =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "maria@example.com",
               name: "Maria",
               roles: ["games"]
             })
             |> json_response(200)

    assert_receive {:email, _}, 1_000

    assert [%{"name" => "Coach Kim"}, %{"name" => "Maria", "invite_expires_at" => _}] =
             people(conn, org.program)

    assert %{"roles" => ["coach", "practice"]} =
             conn
             |> put(~p"/api/programs/#{org.program}/people/#{id}", %{roles: ["practice", "coach"]})
             |> json_response(200)

    assert conn |> post(~p"/api/programs/#{org.program}/people/#{id}/invite") |> response(204)
    assert_receive {:email, _}, 1_000

    assert conn
           |> put(~p"/api/programs/#{org.program}/people/#{id}", %{roles: []})
           |> response(204)

    assert [%{"name" => "Coach Kim"}] = people(conn, org.program)
  end

  test "refusals: no roles, the last admin, someone in another organization", %{
    conn: conn,
    org: org,
    coach: coach
  } do
    assert %{"error" => "Choose at least one role."} =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "x@example.com",
               name: "X",
               roles: []
             })
             |> json_response(400)

    assert %{"error" => "Girls' basketball needs an admin. Make someone else an admin first."} =
             conn
             |> put(~p"/api/programs/#{org.program}/people/#{coach.id}", %{roles: ["coach"]})
             |> json_response(422)

    assert %{"error" => _} =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "not-an-email",
               name: "X",
               roles: ["games"]
             })
             |> json_response(400)
  end

  test "only an admin of the program may manage its people", %{org: org, coach: coach} do
    {:ok, scorer} = Accounts.create_user("scorer@example.com", "Scorer")
    :ok = Accounts.grant(scorer, org.program, [:games, :coach])
    scorer_conn = conn_for(org.org, scorer)

    assert scorer_conn |> get(~p"/api/programs/#{org.program}/people") |> json_response(403)

    assert scorer_conn
           |> post(~p"/api/programs/#{org.program}/people", %{
             email: "x@example.com",
             name: "X",
             roles: ["games"]
           })
           |> json_response(403)

    assert scorer_conn
           |> put(~p"/api/programs/#{org.program}/people/#{coach.id}", %{roles: []})
           |> json_response(403)

    # Another organization's program is out of reach, even for its own admins' peers.
    other = org!("Other High")
    conn = conn_for(org.org, coach)
    assert conn |> get(~p"/api/programs/#{other.program}/people") |> json_response(403)
  end

  test "an organization admin may manage any program", %{org: org} do
    {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
    :ok = Accounts.make_org_admin(ana, org.org)
    assert [_ | _] = people(conn_for(org.org, ana), org.program)
  end

  test "an admin sees the devices of the program's people, and can sign them out",
       %{conn: conn, org: org} do
    {:ok, scorer} = Accounts.create_user("scorer@example.com", "Scorer")
    :ok = Accounts.grant(scorer, org.program, [:games])
    {scorers, _} = Devices.create!(org.org, "Scorer's phone", user: scorer)

    devices =
      conn
      |> get(~p"/api/programs/#{org.program}/devices")
      |> json_response(200)
      |> Map.fetch!("devices")

    assert %{"user" => %{"name" => "Scorer"}} = Enum.find(devices, &(&1["id"] == scorers.id))

    assert conn |> delete(~p"/api/devices/#{scorers.id}") |> response(204)

    refute Enum.any?(
             conn
             |> get(~p"/api/programs/#{org.program}/devices")
             |> json_response(200)
             |> Map.fetch!("devices"),
             &(&1["id"] == scorers.id)
           )

    # Renaming stays the device owner's.
    {other_phone, _} = Devices.create!(org.org, "Scorer's other phone", user: scorer)

    assert conn
           |> patch(~p"/api/devices/#{other_phone.id}", %{name: "Mine"})
           |> json_response(403)
  end

  test "without a sender address, the invite still happens and says the email wasn't sent",
       %{conn: conn, org: org} do
    no_sender()

    assert %{"emailed" => false} =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "ana@example.com",
               name: "Ana",
               roles: ["games"]
             })
             |> json_response(200)

    refute_receive {:email, _}, 100
  end

  test "without email, the invite still happens and says the email wasn't sent", %{
    conn: conn,
    org: org
  } do
    mail_off()

    assert %{"emailed" => false, "person" => %{"name" => "Maria"}} =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "maria@example.com",
               name: "Maria",
               roles: ["games"]
             })
             |> json_response(200)

    refute_receive {:email, _}, 100
  end

  test "resending is only for someone who hasn't signed in", %{conn: conn, org: org, coach: coach} do
    Accounts.signed_in!(coach)

    assert %{"error" => "They've already signed in."} =
             conn
             |> post(~p"/api/programs/#{org.program}/people/#{coach.id}/invite")
             |> json_response(409)

    refute_receive {:email, _}, 100
  end

  test "inviting someone at another school is refused without saying so", %{conn: conn, org: org} do
    other = org!("Other High")
    {:ok, ben} = Accounts.create_user("ben@example.com", "Ben")
    :ok = Accounts.grant(ben, other.program, [:coach])

    assert %{"error" => "Couldn't invite that address. Ask them to use a different email."} =
             conn
             |> post(~p"/api/programs/#{org.program}/people", %{
               email: "ben@example.com",
               name: "Ben",
               roles: ["games"]
             })
             |> json_response(422)
  end

  test "a program admin can't sign out an organization admin's devices", %{conn: conn, org: org} do
    {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
    :ok = Accounts.make_org_admin(ana, org.org)
    :ok = Accounts.grant(ana, org.program, [:coach])
    {anas, _} = Devices.create!(org.org, "Ana's phone", user: ana)

    assert conn |> delete(~p"/api/devices/#{anas.id}") |> json_response(403)

    {:ok, dan} = Accounts.create_user("dan@example.com", "Dan")
    :ok = Accounts.make_org_admin(dan, org.org)
    assert conn_for(org.org, dan) |> delete(~p"/api/devices/#{anas.id}") |> response(204)
  end
end
