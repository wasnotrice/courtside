defmodule Courtside.SyncHelpers do
  @moduledoc """
  Builders for sync tests. Mutations use string keys, as they arrive from JSON.
  """

  alias Courtside.{Accounts, Devices, Organizations, Repo, Sync}
  alias Courtside.Schema.{Device, Program}

  import Ecto.Query

  def uuid, do: Ecto.UUID.generate()

  def mutation(id, name, args), do: %{"id" => id, "name" => name, "args" => stringify(args)}

  @doc """
  Creates an organization with a girls' basketball program, a varsity team and
  the 2026–27 season, pushed by a setup client of its own. Returns their ids.
  """
  def org!(name \\ "Test High") do
    org = Organizations.create!(name).id
    server_device!(org)
    ids = %{org: org, program: uuid(), team: uuid(), season: uuid()}

    push!(org, "setup-" <> org, [
      {"program.put", %{id: ids.program, name: "Girls' basketball", sport: "basketball"}},
      {"team.put", %{id: ids.team, program_id: ids.program, name: "Varsity"}},
      {"season.put",
       %{id: ids.season, name: "2026–27", starts_on: "2026-08-01", ends_on: "2027-07-31"}}
    ])

    ids
  end

  @doc "Pushes `{name, args}` pairs as `client`, numbering them from `first_id`."
  def push!(org, client, specs, first_id \\ 1) do
    mutations =
      specs
      |> Enum.with_index(first_id)
      |> Enum.map(fn {{name, args}, id} -> mutation(id, name, args) end)

    {:ok, result} = Sync.push(org, client, mutations, server_device!(org))
    result
  end

  def pull!(org, client, cursor \\ 0) do
    {:ok, result} = Sync.pull(org, client, cursor, server_device!(org))
    result
  end

  @doc """
  A player, a makes drill and a 50-shot run in the org's program, pushed by
  `client` as mutations 1 to 3. Returns `org` merged with their ids.
  """
  def seed!(org, client) do
    ids = Map.merge(org, %{player: uuid(), drill: uuid(), run: uuid()})

    push!(org.org, client, [
      {"player.put", %{id: ids.player, program_id: org.program, name: "Ana"}},
      {"drill.put",
       %{
         id: ids.drill,
         program_id: org.program,
         name: "Free throws",
         kind: "makes",
         default_setup: 50,
         archived: false
       }},
      {"run.create",
       %{id: ids.run, program_id: org.program, date: "2026-11-06", drill_id: ids.drill, setup: 50}}
    ])

    ids
  end

  @doc """
  A device whose user can do anything in `org` as it is now: an organization admin
  and Coach of each of its programs. Only a device with a user authenticates.
  Returns `{device, token}`.
  """
  def admin_device!(org, name \\ "Coach's phone") do
    {:ok, user} = Accounts.create_user("#{uuid()}@example.com", "Coach")
    :ok = Accounts.make_org_admin(user, org)

    for program <- Repo.all(from p in Program, where: p.organization_id == ^org, select: p.id),
        do: :ok = Accounts.grant(user, program, [:coach])

    Devices.create!(org, name, user: user)
  end

  @doc """
  The id of the organization's test device, which push!/3 and pull!/3 sync as by
  calling `Courtside.Sync` directly. It has no user, so it has full access there but
  its token wouldn't authenticate: over HTTP, use `admin_device!/2`. Made on first use;
  org!/1 makes it up front, so concurrent pushes only look it up.
  """
  def server_device!(org) do
    case Repo.get_by(Device, organization_id: org, name: "Test phone") do
      nil -> elem(Devices.create!(org, "Test phone"), 0).id
      device -> device.id
    end
  end

  def player(org, name \\ "Ana"), do: %{id: uuid(), program_id: org.program, name: name}

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)
end
