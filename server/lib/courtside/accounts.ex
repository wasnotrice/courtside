defmodule Courtside.Accounts do
  @moduledoc """
  People and what they may do (docs/games-plan.md, "Phase 4: sign-in").

  A user holds roles per program, any combination of:

    * `:admin`: invite people, change their roles, see and revoke their devices;
    * `:coach`: all the program's data;
    * `:games`: games and plays;
    * `:practice`: drill runs and results.

  Any role in a program lets them read all of it. An organization admin can create
  programs and is an admin of every program in the organization.

  A user's scope is what they may do in an organization (`scope/2`). Its id changes
  whenever it does: pull returns the scope, and a phone that sees a new id pulls from
  scratch.
  """

  import Ecto.Query

  alias Courtside.{Devices, Repo}
  alias Courtside.Schema.{OrganizationAdmin, Program, ProgramRole, User}

  @type role :: :admin | :coach | :games | :practice
  def roles, do: ProgramRole.roles()

  @typedoc """
  A user's scope in one organization: whether they're its admin, and their roles by
  program id. `id` changes whenever it does.
  """
  @type scope :: %{
          id: String.t(),
          org_admin: boolean(),
          roles: %{String.t() => MapSet.t(role())}
        }

  @doc "Creates a user. The email is trimmed and lowercased."
  @spec create_user(String.t(), String.t()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def create_user(email, name) do
    %User{scope_id: Ecto.UUID.generate()}
    |> Ecto.Changeset.change(email: normalize(email), name: String.trim(name))
    |> Ecto.Changeset.validate_required([:email, :name])
    |> Ecto.Changeset.validate_format(:email, ~r/^[^\s@]+@[^\s@]+$/)
    |> Ecto.Changeset.unique_constraint(:email)
    |> Repo.insert()
  end

  # An invite lets someone sign in for this long, until they first do.
  @invite_days 7

  @doc """
  Gives the user these roles in the program, keeping any they hold. A user belongs to
  one organization for now, so roles in another are refused.
  """
  @spec grant(User.t(), String.t(), [role()]) :: :ok | {:error, :other_organization}
  def grant(%User{} = user, program_id, roles) do
    org = program_organization!(program_id)
    now = DateTime.utc_now(:second)

    rows =
      for r <- roles, do: %{user_id: user.id, program_id: program_id, role: r, inserted_at: now}

    with :ok <- check_organization(user, org) do
      Repo.transaction(fn ->
        Repo.insert_all(ProgramRole, rows, on_conflict: :nothing)
        new_scope!(user)
      end)

      :ok
    end
  end

  @doc "Makes the user an organization admin: they can create programs and administer all."
  @spec make_org_admin(User.t(), String.t()) :: :ok | {:error, :other_organization}
  def make_org_admin(%User{} = user, organization_id) do
    with :ok <- check_organization(user, organization_id) do
      Repo.transaction(fn ->
        Repo.insert_all(
          OrganizationAdmin,
          [
            %{
              user_id: user.id,
              organization_id: organization_id,
              inserted_at: DateTime.utc_now(:second)
            }
          ],
          on_conflict: :nothing
        )

        new_scope!(user)
      end)

      :ok
    end
  end

  @doc "Records that an invite email was sent now, which starts its #{@invite_days} days."
  @spec invited!(User.t(), DateTime.t()) :: User.t()
  def invited!(%User{} = user, now \\ DateTime.utc_now(:second)),
    do: user |> Ecto.Changeset.change(invited_at: now) |> Repo.update!()

  @doc "Records the user's first sign-in; later ones change nothing."
  @spec signed_in!(User.t(), DateTime.t()) :: User.t()
  def signed_in!(user, now \\ DateTime.utc_now(:second))

  def signed_in!(%User{signed_in_at: nil} = user, now),
    do: user |> Ecto.Changeset.change(signed_in_at: now) |> Repo.update!()

  def signed_in!(%User{} = user, _now), do: user

  @doc """
  Whether the user may sign in: they have before, or were invited in the last
  #{@invite_days} days.
  """
  @spec can_sign_in?(User.t(), DateTime.t()) :: boolean()
  def can_sign_in?(user, now \\ DateTime.utc_now(:second))
  def can_sign_in?(%User{signed_in_at: %DateTime{}}, _now), do: true
  def can_sign_in?(%User{invited_at: nil}, _now), do: false

  def can_sign_in?(%User{invited_at: invited}, now),
    do: DateTime.compare(now, DateTime.add(invited, @invite_days, :day)) != :gt

  @doc """
  Takes these roles in the program away from the user. If they're left with no role
  in the organization (and don't administer it), their devices there are revoked.
  """
  @spec revoke(User.t(), String.t(), [role()]) :: :ok
  def revoke(%User{} = user, program_id, roles) do
    Repo.transaction(fn ->
      Repo.delete_all(
        from r in ProgramRole,
          where: r.user_id == ^user.id and r.program_id == ^program_id and r.role in ^roles
      )

      new_scope!(user)

      org = program_organization!(program_id)
      if no_roles?(user, org), do: Devices.revoke_all(user.id, org)
    end)

    :ok
  end

  @doc "The user with this email (trimmed and lowercased), or nil."
  @spec get_user_by_email(String.t()) :: User.t() | nil
  def get_user_by_email(email), do: Repo.get_by(User, email: normalize(email))

  @doc """
  Every user by email, with whether they administer an organization and their roles as
  `{program name, roles}`, sorted.
  """
  @spec list_users() :: [%{user: User.t(), org_admin: boolean(), roles: [{String.t(), [role()]}]}]
  def list_users do
    roles =
      from(r in ProgramRole,
        join: p in Program,
        on: p.id == r.program_id,
        order_by: [p.name, r.role],
        select: {r.user_id, p.name, r.role}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), fn {_user, program, role} -> {program, role} end)

    admins = MapSet.new(Repo.all(from a in OrganizationAdmin, select: a.user_id))

    for user <- Repo.all(from u in User, order_by: u.email) do
      by_program =
        roles
        |> Map.get(user.id, [])
        |> Enum.chunk_by(&elem(&1, 0))
        |> Enum.map(fn [{program, _} | _] = chunk -> {program, Enum.map(chunk, &elem(&1, 1))} end)

      %{user: user, org_admin: MapSet.member?(admins, user.id), roles: by_program}
    end
  end

  @doc """
  The organization the user belongs to (through their roles, or as its admin), or nil
  if none. One for now (docs/games-plan.md, "People and roles").
  """
  @spec organization_of(User.t()) :: String.t() | nil
  def organization_of(%User{} = user), do: user |> organizations() |> List.first()

  @spec get_user!(String.t()) :: User.t()
  def get_user!(id), do: Repo.get!(User, id)

  @doc "The user's scope in the organization: what they may do there."
  @spec scope(User.t(), String.t()) :: scope()
  def scope(%User{} = user, organization_id) do
    roles =
      from(r in ProgramRole,
        join: p in Program,
        on: p.id == r.program_id,
        where: r.user_id == ^user.id and p.organization_id == ^organization_id,
        select: {r.program_id, r.role}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {program, roles} -> {program, MapSet.new(roles)} end)

    org_admin =
      Repo.exists?(
        from a in OrganizationAdmin,
          where: a.user_id == ^user.id and a.organization_id == ^organization_id
      )

    scope_id = Repo.one!(from u in User, where: u.id == ^user.id, select: u.scope_id)
    %{id: scope_id, org_admin: org_admin, roles: roles}
  end

  # The organizations the user belongs to: those of their programs and the ones they
  # administer. One, for now (docs/games-plan.md, "People and roles").
  defp check_organization(user, org) do
    if Enum.all?(organizations(user), &(&1 == org)), do: :ok, else: {:error, :other_organization}
  end

  defp organizations(user) do
    from_roles =
      from(r in ProgramRole,
        join: p in Program,
        on: p.id == r.program_id,
        where: r.user_id == ^user.id,
        select: p.organization_id
      )

    from_admin =
      from(a in OrganizationAdmin, where: a.user_id == ^user.id, select: a.organization_id)

    Repo.all(union(from_roles, ^from_admin))
  end

  defp program_organization!(program_id),
    do: Repo.one!(from p in Program, where: p.id == ^program_id, select: p.organization_id)

  defp no_roles?(user, org) do
    scope = scope(user, org)
    not scope.org_admin and scope.roles == %{}
  end

  defp new_scope!(user) do
    {1, _} =
      Repo.update_all(from(u in User, where: u.id == ^user.id),
        set: [scope_id: Ecto.UUID.generate(), updated_at: DateTime.utc_now(:second)]
      )
  end

  defp normalize(email), do: email |> String.trim() |> String.downcase()
end
