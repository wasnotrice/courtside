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

  alias Courtside.{Database, Devices, Repo}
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

  @doc """
  Sets the user's roles in the program to exactly `roles`; none removes them from it.
  A program can't be left without an admin unless its organization has an admin, who
  administers every program.
  """
  @spec set_roles(User.t(), String.t(), [role()]) :: :ok | {:error, :last_admin}
  def set_roles(%User{} = user, program_id, roles) do
    # One writing transaction (run one at a time), so two admins removing each other
    # at once can't both pass the check and leave the program with no admin.
    Database.write_transaction(fn ->
      current =
        Map.get(scope(user, program_organization!(program_id)).roles, program_id, MapSet.new())

      wanted = MapSet.new(roles)

      if :admin in current and :admin not in wanted and last_admin?(user, program_id) do
        Repo.rollback(:last_admin)
      else
        to_add = MapSet.difference(wanted, current) |> MapSet.to_list()
        to_remove = MapSet.difference(current, wanted) |> MapSet.to_list()
        if to_add != [], do: :ok = grant(user, program_id, to_add)
        if to_remove != [], do: :ok = revoke(user, program_id, to_remove)
      end
    end)
    |> case do
      {:ok, _} -> :ok
      {:error, :last_admin} -> {:error, :last_admin}
    end
  end

  @doc """
  Invites someone to a program with `roles`: creates the user if the email is new (an
  existing user keeps their name), grants the roles, starts their #{@invite_days} days
  if they've never signed in, and emails them how to get the app and sign in. The
  email isn't sent if the server can't send email (`Courtside.Mailer.ready?/0`).
  """
  @spec invite(User.t() | nil, String.t(), String.t(), String.t(), [role()]) ::
          {:ok, User.t()}
          | {:error, :no_roles | :other_organization | Ecto.Changeset.t()}
  def invite(_inviter, _program_id, _email, _name, []), do: {:error, :no_roles}

  def invite(inviter, program_id, email, name, roles) do
    with {:ok, user} <- existing_or_new(email, name),
         :ok <- grant(user, program_id, roles) do
      {:ok, send_invite(inviter, program_id, user)}
    end
  end

  @doc """
  Emails the invite again and restarts its #{@invite_days} days, for someone who hasn't
  signed in yet.
  """
  @spec resend_invite(User.t() | nil, String.t(), User.t()) :: :ok | {:error, :signed_in}
  def resend_invite(_inviter, _program_id, %User{signed_in_at: %DateTime{}}),
    do: {:error, :signed_in}

  def resend_invite(inviter, program_id, %User{} = user) do
    send_invite(inviter, program_id, user)
    :ok
  end

  @doc """
  The people with a role in the program, by name: their roles, and `:signed_in`,
  `:invited` (with when the invite expires) or `:expired`.
  """
  @spec people(String.t()) :: [map()]
  def people(program_id) do
    from(r in ProgramRole,
      join: u in User,
      on: u.id == r.user_id,
      where: r.program_id == ^program_id,
      order_by: [u.name, u.email, r.role],
      select: {u, r.role}
    )
    |> Repo.all()
    |> Enum.chunk_by(fn {u, _} -> u.id end)
    |> Enum.map(fn [{user, _} | _] = rows ->
      %{
        user: user,
        roles: Enum.map(rows, &elem(&1, 1)),
        status: status(user),
        invite_expires_at: user.invited_at && DateTime.add(user.invited_at, @invite_days, :day)
      }
    end)
  end

  defp status(%User{signed_in_at: %DateTime{}}), do: :signed_in
  defp status(user), do: if(can_sign_in?(user), do: :invited, else: :expired)

  defp existing_or_new(email, name) do
    case get_user_by_email(email) do
      nil -> create_user(email, name)
      user -> {:ok, user}
    end
  end

  defp send_invite(inviter, program_id, user) do
    user = if user.signed_in_at, do: user, else: invited!(user)
    program = Repo.get!(Program, program_id)

    if Courtside.Mailer.ready?() do
      user |> invite_email(inviter, program) |> Courtside.Mailer.deliver_later("an invite")
    end

    user
  end

  defp invite_email(user, inviter, program) do
    url = CourtsideWeb.Endpoint.url()
    by = if inviter, do: "#{inviter.name} added you", else: "You've been added"

    Swoosh.Email.new(
      to: {user.name, user.email},
      from: Courtside.Mailer.from(),
      subject: "You're invited to Courtside",
      text_body: """
      #{by} to Courtside for #{program.name}.

      On an iPhone: open #{url} in Safari, tap Share, then Add to Home Screen. Open
      Courtside from your home screen and sign in with this email address, #{user.email}.
      We'll email you a code to type in.

      On an Android phone: open #{url} in Chrome, choose Install app from the menu, then
      sign in the same way.

      This invite works for #{@invite_days} days.
      """
    )
  end

  # Whether the user is the program's only admin and nobody administers its organization.
  defp last_admin?(user, program_id) do
    org = program_organization!(program_id)

    other_admins =
      Repo.exists?(
        from r in ProgramRole,
          where: r.program_id == ^program_id and r.role == :admin and r.user_id != ^user.id
      )

    org_admins = Repo.exists?(from a in OrganizationAdmin, where: a.organization_id == ^org)
    not other_admins and not org_admins
  end

  @doc """
  The program in `actor`'s organization that `actor` (the requesting device) may manage
  people in, or nil: its admins, the organization's admins, and a device without a
  user, which has full access until launch.
  """
  @spec administered_program(Courtside.Schema.Device.t(), term()) :: Program.t() | nil
  def administered_program(actor, program_id) do
    with {:ok, id} <- Ecto.UUID.cast(program_id),
         %Program{} = program <- Repo.get(Program, id),
         true <- program.organization_id == actor.organization_id,
         true <- administers?(actor, program.id) do
      program
    else
      _ -> nil
    end
  end

  @doc """
  Whether `actor` may sign out `device`: its own user's, or, for an admin, a device of
  someone with a role in a program they administer (an organization admin, anyone's in
  the organization).
  """
  @spec may_revoke?(Courtside.Schema.Device.t(), Courtside.Schema.Device.t()) :: boolean()
  def may_revoke?(actor, device) do
    cond do
      Devices.manageable_by?(device, actor) -> true
      device.organization_id != actor.organization_id -> false
      is_nil(actor.user_id) -> true
      is_nil(device.user_id) -> scope_of(actor).org_admin
      # Only an organization admin can sign out another organization admin's devices.
      org_admin?(device.user_id, device.organization_id) -> scope_of(actor).org_admin
      true -> administers_someone?(actor, device.user_id)
    end
  end

  defp org_admin?(user_id, org) do
    Repo.exists?(
      from a in OrganizationAdmin, where: a.user_id == ^user_id and a.organization_id == ^org
    )
  end

  defp administers?(%{user_id: nil}, _program_id), do: true

  defp administers?(actor, program_id) do
    scope = scope_of(actor)
    scope.org_admin or :admin in Map.get(scope.roles, program_id, MapSet.new())
  end

  defp administers_someone?(actor, user_id) do
    scope = scope_of(actor)

    scope.org_admin or
      Repo.exists?(
        from r in ProgramRole,
          where:
            r.user_id == ^user_id and
              r.program_id in ^for({p, roles} <- scope.roles, :admin in roles, do: p)
      )
  end

  defp scope_of(actor), do: scope(%User{id: actor.user_id}, actor.organization_id)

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
