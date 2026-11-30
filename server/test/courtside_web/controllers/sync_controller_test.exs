defmodule CourtsideWeb.SyncControllerTest do
  use CourtsideWeb.ConnCase, async: true

  import Courtside.SyncHelpers
  import Ecto.Query

  alias Courtside.Sync

  setup do
    org = org!()
    %{org: org, conn: device_conn(org.org)}
  end

  # A conn carrying a new device token for `org`.
  defp device_conn(org, name \\ "Coach's phone") do
    {_, token} = admin_device!(org, name)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  test "push then pull round-trips over JSON", %{conn: conn, org: org} do
    p = player(org)

    body = %{
      client_id: "phone",
      mutations: [
        %{id: 1, name: "player.put", args: p},
        %{id: 2, name: "player.put", args: %{p | id: uuid(), name: ""}}
      ]
    }

    assert %{"last_mutation_id" => 2, "rejections" => [rejection]} =
             conn |> post(~p"/api/push", body) |> json_response(200)

    assert %{"mutation_id" => 2, "name" => "player.put", "args" => %{"name" => ""}, "reason" => _} =
             rejection

    pulled =
      conn
      |> get(~p"/api/pull?client_id=phone&cursor=0")
      |> json_response(200)

    assert %{
             "cursor" => cursor,
             "data_id" => data_id,
             "last_mutation_id" => 2,
             "rejections" => [%{"mutation_id" => 2}]
           } = pulled

    assert is_integer(cursor) and cursor > 0
    assert is_binary(data_id)
    id = p.id
    assert [%{"id" => ^id, "name" => "Ana", "deleted" => false}] = pulled["changes"]["players"]

    assert %{"drills" => [], "runs" => [], "results" => [], "roster_entries" => []} =
             pulled["changes"]
  end

  test "cursor defaults to 0" do
    other = Courtside.Organizations.create!("Empty High")

    assert %{"cursor" => 0} =
             device_conn(other.id)
             |> get(~p"/api/pull?client_id=phone")
             |> json_response(200)
  end

  test "rejects malformed requests", %{conn: conn} do
    assert %{"error" => _} = conn |> post(~p"/api/push", %{mutations: []}) |> json_response(400)

    assert %{"error" => _} =
             conn
             |> post(~p"/api/push", %{
               client_id: "phone",
               mutations: [%{id: "1", name: "player.put"}]
             })
             |> json_response(400)

    assert %{"error" => _} =
             conn
             |> get(~p"/api/pull?client_id=phone&cursor=-1")
             |> json_response(400)

    assert %{"error" => _} = conn |> get(~p"/api/pull") |> json_response(400)
  end

  # HTTP errors, never rejections: the phone keeps its queue and retries.
  test "organization and size problems are HTTP errors", %{conn: conn, org: org} do
    conn
    |> post(~p"/api/push", %{client_id: "phone", mutations: []})
    |> json_response(200)

    other = org!("Other High")

    assert %{"error" => "That client belongs to another organization."} =
             device_conn(other.org)
             |> get(~p"/api/pull?client_id=phone")
             |> json_response(403)

    too_many =
      for i <- 1..(Sync.max_mutations() + 1),
          do: %{id: i, name: "player.put", args: player(org)}

    assert %{"error" => _} =
             conn
             |> post(~p"/api/push", %{client_id: "phone", mutations: too_many})
             |> json_response(413)
  end

  test "allowed origins get CORS headers, others don't", %{conn: conn} do
    preflight =
      conn
      |> put_req_header("origin", "tauri://localhost")
      |> options(~p"/api/push")

    assert preflight.status == 204
    assert get_resp_header(preflight, "access-control-allow-origin") == ["tauri://localhost"]

    other =
      conn
      |> put_req_header("origin", "https://evil.example")
      |> get(~p"/api/pull?client_id=phone")

    assert get_resp_header(other, "access-control-allow-origin") == []
  end

  test "history returns a row's changes as JSON, newest first", %{conn: conn, org: org} do
    p = player(org, "Ana")

    conn
    |> post(~p"/api/push", %{
      client_id: "phone",
      mutations: [
        %{id: 1, name: "player.put", args: p},
        %{id: 2, name: "player.put", args: %{id: p.id, name: "Ana B"}}
      ]
    })
    |> json_response(200)

    assert %{"entries" => [rename, _create]} =
             conn
             |> get(~p"/api/history?table=players&key=#{p.id}")
             |> json_response(200)

    assert %{
             "name" => "player.put",
             "accepted" => true,
             "changes" => %{"name" => ["Ana", "Ana B"]}
           } =
             rename

    assert %{"error" => _} =
             conn |> get(~p"/api/history?table=players") |> json_response(400)
  end

  describe "device tokens" do
    test "push, pull, history and device need a valid token", %{org: org} do
      {device, token} = admin_device!(org.org, "Lost phone")
      :ok = Courtside.Devices.revoke(device.id)

      for auth <- [nil, "Bearer nope", "Bearer " <> token, token] do
        conn =
          if auth, do: put_req_header(build_conn(), "authorization", auth), else: build_conn()

        for conn <- [
              post(conn, ~p"/api/push", %{client_id: "phone", mutations: []}),
              get(conn, ~p"/api/pull?client_id=phone"),
              get(conn, ~p"/api/history?table=players&key=x"),
              get(conn, ~p"/api/device")
            ] do
          assert %{"error" => "Sign in on this phone."} = json_response(conn, 401)
        end
      end

      assert build_conn() |> get(~p"/api/health") |> response(200)
    end

    test "the device endpoint names the token's device and organization", %{org: org} do
      {device, token} = admin_device!(org.org, "Scorer's iPhone")
      id = device.id
      org_id = org.org

      assert %{"id" => ^id, "name" => "Scorer's iPhone", "organization_id" => ^org_id} =
               build_conn()
               |> put_req_header("authorization", "Bearer " <> token)
               |> get(~p"/api/device")
               |> json_response(200)
    end

    test "a client id belongs to the device that first pushed with it, until that device is revoked",
         %{org: org} do
      {first, token} = admin_device!(org.org, "Old phone")
      first_conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)
      second_conn = device_conn(org.org, "New phone")
      push = %{client_id: "phone", mutations: [%{id: 1, name: "player.put", args: player(org)}]}

      first_conn |> post(~p"/api/push", push) |> json_response(200)

      assert %{"error" => "That client belongs to another device."} =
               second_conn |> post(~p"/api/push", push) |> json_response(403)

      assert %{"error" => "That client belongs to another device."} =
               second_conn |> get(~p"/api/pull?client_id=phone") |> json_response(403)

      :ok = Courtside.Devices.revoke(first.id)

      assert %{"last_mutation_id" => 1} =
               second_conn |> get(~p"/api/pull?client_id=phone") |> json_response(200)

      assert %{"last_mutation_id" => 1} =
               second_conn |> post(~p"/api/push", push) |> json_response(200)
    end

    test "an expired device's client id goes to the next device, like a revoked one's",
         %{org: org} do
      {old, token} = admin_device!(org.org, "Old phone")
      old_conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)
      push = %{client_id: "phone", mutations: [%{id: 1, name: "player.put", args: player(org)}]}
      old_conn |> post(~p"/api/push", push) |> json_response(200)

      # The old token goes unused for over a year.
      long_ago = DateTime.add(DateTime.utc_now(:second), -366, :day)

      Courtside.Repo.update_all(
        from(d in Courtside.Schema.Device, where: d.id == ^old.id),
        set: [last_used_at: long_ago]
      )

      assert %{"last_mutation_id" => 1} =
               device_conn(org.org, "Same phone, new token")
               |> get(~p"/api/pull?client_id=phone")
               |> json_response(200)
    end

    # Launch: a pilot device (no user) is refused, its phone signs in as a new device and
    # sends the rest of its queue under the same client id, skipping what was applied.
    test "a device without a user leaves its client id, and queue, to the phone's signed-in device",
         %{org: org} do
      {pilot, pilot_token} = Courtside.Devices.create!(org.org, "Pilot phone")
      [ana, bea] = [player(org, "Ana"), player(org, "Bea")]
      queue = [%{id: 1, name: "player.put", args: ana}, %{id: 2, name: "player.put", args: bea}]

      # Before launch the pilot device pushed the first change, but never heard back.
      {:ok, _} = Sync.push(org.org, "phone", [mutation(1, "player.put", ana)], pilot.id)

      pilot_conn = put_req_header(build_conn(), "authorization", "Bearer " <> pilot_token)
      assert pilot_conn |> get(~p"/api/pull?client_id=phone") |> json_response(401)

      signed_in = device_conn(org.org, "Pilot phone, signed in")

      assert %{"last_mutation_id" => 1} =
               signed_in |> get(~p"/api/pull?client_id=phone") |> json_response(200)

      assert %{"last_mutation_id" => 2, "rejections" => []} =
               signed_in
               |> post(~p"/api/push", %{client_id: "phone", mutations: queue})
               |> json_response(200)

      players =
        signed_in
        |> get(~p"/api/pull?client_id=phone")
        |> json_response(200)
        |> get_in(["changes", "players"])

      assert players |> Enum.map(& &1["name"]) |> Enum.sort() == ["Ana", "Bea"]
    end
  end
end
