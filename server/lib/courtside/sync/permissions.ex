defmodule Courtside.Sync.Permissions do
  @moduledoc """
  Who may make a change: the same rules and messages as web/src/lib/sync/permissions.ts,
  checked against the shared cases in spec/mutations/roles.json.

  A change is checked against the program of the row it touches: the row as it is now
  (deleted or not) if it exists in the organization, otherwise the program its
  arguments name. If the row can't be found, nothing is checked here and the mutator's
  own refusal applies. The roles each change needs:

    * creating a program: organization admin; editing one, and teams, players, the
      roster and drills: Coach;
    * seasons: Coach in any program;
    * drill runs and results: Coach or Practice;
    * games and plays: Coach or Games.

  An organization admin is a coach in every program, whatever roles they hold.
  """

  alias Courtside.Repo
  alias Courtside.Schema.{Drill, DrillRun, Game, Play, Player, Program, RosterEntry, Team}

  @coach [:coach]
  @games [:coach, :games]
  @practice [:coach, :practice]

  @doc """
  `:ok`, or `{:error, reason}`. A nil scope (no user: only callers inside the server, see
  `Courtside.Sync`) may do anything.
  """
  @spec check(String.t(), map(), map()) :: :ok | {:error, String.t()}
  def check(_name, _args, %{scope: nil}), do: :ok

  def check("program.put", args, %{scope: scope} = ctx) do
    case get(Program, args["id"], ctx) do
      nil ->
        if scope.org_admin,
          do: :ok,
          else: {:error, "Only an organization admin can create a program."}

      program ->
        need(scope, program, @coach)
    end
  end

  def check("season.put", _args, %{scope: scope}) do
    if scope.org_admin or Enum.any?(scope.roles, fn {_program, roles} -> :coach in roles end),
      do: :ok,
      else: {:error, "Only a coach can change seasons."}
  end

  def check(name, args, ctx) when name in ~w(team.put player.put drill.put) do
    schema = %{"team.put" => Team, "player.put" => Player, "drill.put" => Drill}[name]
    program_id = field(get(schema, args["id"], ctx), :program_id) || args["program_id"]
    need(ctx.scope, get(Program, program_id, ctx), @coach)
  end

  def check(name, args, ctx) when name in ~w(roster.put roster.remove) do
    team_id = field(get(RosterEntry, args["id"], ctx), :team_id) || args["team_id"]
    need(ctx.scope, program_of_team(team_id, ctx), @coach)
  end

  def check(name, args, ctx) when name in ~w(run.create run.set_setup run.delete run.restore) do
    program_id = field(get(DrillRun, args["id"], ctx), :program_id) || args["program_id"]
    need(ctx.scope, get(Program, program_id, ctx), @practice)
  end

  def check(name, args, ctx) when name in ~w(result.set_value result.set_setup result.clear) do
    program_id = field(get(DrillRun, args["drill_run_id"], ctx), :program_id)
    need(ctx.scope, get(Program, program_id, ctx), @practice)
  end

  def check(name, args, ctx) when name in ~w(game.put game.delete game.restore) do
    team_id = field(get(Game, args["id"], ctx), :team_id) || args["team_id"]
    need(ctx.scope, program_of_team(team_id, ctx), @games)
  end

  def check(name, args, ctx) when name in ~w(play.put play.delete) do
    game_id = field(get(Play, args["id"], ctx), :game_id) || args["game_id"]
    need(ctx.scope, program_of_team(field(get(Game, game_id, ctx), :team_id), ctx), @games)
  end

  # No program means no row: every synced row's program (or team or game, and so program)
  # is a non-null foreign key, so a row that exists always resolves. The row is missing
  # or another organization's, and the mutator refuses it with its own message.
  defp need(_scope, nil, _roles), do: :ok

  defp need(scope, program, roles) do
    held = Map.get(scope.roles, program.id, MapSet.new())

    cond do
      scope.org_admin -> :ok
      Enum.any?(roles, &(&1 in held)) -> :ok
      roles == @games -> {:error, "You can't record games for #{program.name}."}
      roles == @practice -> {:error, "You can't record practice for #{program.name}."}
      true -> {:error, "Only a coach can change #{program.name}."}
    end
  end

  defp program_of_team(team_id, ctx),
    do: get(Program, field(get(Team, team_id, ctx), :program_id), ctx)

  # The row with this id in the push's organization, deleted or not; nil if there's none
  # (or the id isn't a UUID).
  defp get(schema, id, ctx) do
    org = ctx.organization_id

    with true <- is_binary(id),
         {:ok, uuid} <- Ecto.UUID.cast(id),
         %{organization_id: ^org} = row <- Repo.get(schema, uuid) do
      row
    else
      _ -> nil
    end
  end

  defp field(nil, _key), do: nil
  defp field(row, key), do: Map.get(row, key)
end
