defmodule CourtsideWeb.AccessTest do
  @moduledoc "The API as a signed-in user: what pull returns, history, and authors."
  use CourtsideWeb.ConnCase, async: true

  import Courtside.SyncHelpers

  alias Courtside.{Accounts, Devices}

  # The org from org!/1 with a second program (boys') and a player in each.
  setup do
    org = org!()
    boys = uuid()
    girl = player(org, "Ana")
    boy = %{id: uuid(), program_id: boys, name: "Ben"}

    Courtside.SyncHelpers.push!(org.org, "setup-2", [
      {"program.put", %{id: boys, name: "Boys' basketball", sport: "basketball"}},
      {"player.put", girl},
      {"player.put", boy}
    ])

    %{org: Map.put(org, :boys, boys), girl: girl, boy: boy}
  end

  defp user_conn(org, roles, opts \\ []) do
    {:ok, user} = Accounts.create_user("#{uuid()}@example.com", Keyword.get(opts, :name, "Maria"))
    for {program, rs} <- roles, do: :ok = Accounts.grant(user, program, rs)
    if opts[:org_admin], do: :ok = Accounts.make_org_admin(user, org)
    {_, token} = Devices.create!(org, "Maria's phone", user: user)

    {Accounts.get_user!(user.id),
     put_req_header(build_conn(), "authorization", "Bearer " <> token)}
  end

  defp pull(conn), do: conn |> get(~p"/api/pull?client_id=#{uuid()}") |> json_response(200)
  defp ids(rows), do: rows |> Enum.map(& &1["id"]) |> Enum.sort()

  test "pull returns the user's programs and the organization's seasons, with their scope",
       %{org: org, girl: girl} do
    {user, conn} = user_conn(org.org, %{org.program => [:games]})
    pulled = pull(conn)

    assert ids(pulled["changes"]["programs"]) == [org.program]
    assert ids(pulled["changes"]["players"]) == [girl.id]
    assert ids(pulled["changes"]["teams"]) == [org.team]
    assert ids(pulled["changes"]["seasons"]) == [org.season]

    scope_id = user.scope_id
    program = org.program

    assert %{"id" => ^scope_id, "org_admin" => false, "roles" => %{^program => ["games"]}} =
             pulled["scope"]
  end

  test "an organization admin sees every program", %{org: org, girl: girl, boy: boy} do
    {_user, admin} = user_conn(org.org, %{}, org_admin: true)
    assert ids(pull(admin)["changes"]["players"]) == Enum.sort([girl.id, boy.id])
    assert %{"org_admin" => true} = pull(admin)["scope"]
  end

  # The pilot's devices, from before sign-in: the phone asks its user to sign in.
  test "a device without a user is refused everywhere", %{org: org} do
    {_, token} = Devices.create!(org.org, "Pilot phone")
    pilot = put_req_header(build_conn(), "authorization", "Bearer " <> token)

    assert pilot |> get(~p"/api/pull?client_id=pilot&cursor=0") |> json_response(401)

    assert pilot
           |> post(~p"/api/push", %{client_id: "pilot", mutations: []})
           |> json_response(401)

    assert pilot |> get(~p"/api/device") |> json_response(401)
    assert pilot |> get(~p"/api/account") |> json_response(401)
    assert pilot |> get(~p"/api/programs/#{org.program}/people") |> json_response(401)
  end

  test "history is readable for rows in the user's programs, and names who made each change",
       %{org: org, girl: girl, boy: boy} do
    {_user, conn} = user_conn(org.org, %{org.program => [:coach]}, name: "Maria")

    conn
    |> post(~p"/api/push", %{
      client_id: "maria-phone",
      mutations: [%{id: 1, name: "player.put", args: %{id: girl.id, name: "Ana B"}}]
    })
    |> json_response(200)

    assert %{"entries" => [rename, create]} =
             conn |> get(~p"/api/history?table=players&key=#{girl.id}") |> json_response(200)

    assert %{"by" => "Maria", "changes" => %{"name" => ["Ana", "Ana B"]}} = rename
    # Made by a device without a user, before sign-in.
    assert %{"by" => nil} = create

    assert %{"error" => "You can't see that."} =
             conn |> get(~p"/api/history?table=players&key=#{boy.id}") |> json_response(403)
  end

  test "a change the user's roles don't allow comes back as a rejection", %{org: org} do
    {_user, conn} = user_conn(org.org, %{org.program => [:games]})
    ben = player(org, "Ben")

    assert %{"last_mutation_id" => 1, "rejections" => [rejection]} =
             conn
             |> post(~p"/api/push", %{
               client_id: "phone",
               mutations: [%{id: 1, name: "player.put", args: ben}]
             })
             |> json_response(200)

    assert rejection["reason"] == "Only a coach can change Girls' basketball."
  end

  test "whoever creates a program becomes its admin and coach, in time for the same push",
       %{org: org} do
    {user, conn} = user_conn(org.org, %{}, org_admin: true)
    program = uuid()

    assert %{"rejections" => []} =
             conn
             |> post(~p"/api/push", %{
               client_id: "admin-phone",
               mutations: [
                 %{
                   id: 1,
                   name: "program.put",
                   args: %{id: program, name: "JV girls", sport: "basketball"}
                 },
                 %{id: 2, name: "team.put", args: %{id: uuid(), program_id: program, name: "JV"}}
               ]
             })
             |> json_response(200)

    scope = Accounts.scope(user, org.org)
    assert scope.roles[program] == MapSet.new([:admin, :coach])
    refute scope.id == user.scope_id
  end

  test "history refuses a table it doesn't know", %{org: org, girl: girl} do
    {_user, conn} = user_conn(org.org, %{org.program => [:coach]})

    assert %{"error" => "You can't see that."} =
             conn |> get(~p"/api/history?table=bogus&key=#{girl.id}") |> json_response(403)
  end
end
