defmodule CourtsideWeb.PeopleController do
  @moduledoc """
  A program's people and their devices, for its admins (docs/games-plan.md, "Screens").
  Online only; none of it is synced. Every action is for a program the requesting
  device may manage (`Courtside.Accounts.administered_program/2`); any other is a 403,
  without saying whether it exists.
  """
  use CourtsideWeb, :controller

  alias Courtside.{Accounts, Devices, Mailer}

  plug :load_program

  def index(%{assigns: %{program: program}} = conn, _params) do
    json(conn, %{people: Enum.map(Accounts.people(program.id), &person_json/1)})
  end

  def create(%{assigns: %{program: program, device: actor}} = conn, %{
        "email" => email,
        "name" => name,
        "roles" => roles
      })
      when is_binary(email) and is_binary(name) do
    with {:ok, roles} <- parse_roles(roles),
         {:ok, user} <- Accounts.invite(inviter(actor), program.id, email, name, roles) do
      json(conn, %{
        person: person_json(find_person(program.id, user.id)),
        emailed: Mailer.ready?()
      })
    else
      {:error, reason} -> refuse(conn, program, reason)
    end
  end

  def create(conn, _params), do: error(conn, :bad_request, "Send a name, an email and roles.")

  def update(%{assigns: %{program: program}} = conn, %{"user_id" => user_id, "roles" => roles}) do
    with %{} = user <- person(program.id, user_id) || {:error, :not_found},
         {:ok, roles} <- parse_roles(roles, allow_none: true),
         :ok <- Accounts.set_roles(user, program.id, roles) do
      case find_person(program.id, user.id) do
        nil -> send_resp(conn, :no_content, "")
        person -> json(conn, person_json(person))
      end
    else
      {:error, reason} -> refuse(conn, program, reason)
    end
  end

  def update(conn, _params), do: error(conn, :bad_request, "Send roles.")

  def resend(%{assigns: %{program: program, device: actor}} = conn, %{"user_id" => user_id}) do
    case person(program.id, user_id) do
      nil ->
        refuse(conn, program, :not_found)

      user ->
        case Accounts.resend_invite(inviter(actor), program.id, user) do
          :ok -> send_resp(conn, :no_content, "")
          {:error, :signed_in} -> error(conn, :conflict, "They've already signed in.")
        end
    end
  end

  def devices(%{assigns: %{program: program}} = conn, _params) do
    devices =
      for {d, u} <- Devices.in_program(program.id) do
        %{id: d.id, name: d.name, last_used_at: d.last_used_at, user: %{id: u.id, name: u.name}}
      end

    json(conn, %{devices: devices})
  end

  defp load_program(%{assigns: %{device: actor}, path_params: %{"program_id" => id}} = conn, _) do
    case Accounts.administered_program(actor, id) do
      nil -> conn |> error(:forbidden, "Only an admin of that program can do that.") |> halt()
      program -> assign(conn, :program, program)
    end
  end

  # Someone with a role in the program.
  defp person(program_id, user_id) do
    case find_person(program_id, user_id) do
      nil -> nil
      %{user: user} -> user
    end
  end

  defp find_person(program_id, user_id),
    do: Enum.find(Accounts.people(program_id), &(&1.user.id == user_id))

  defp inviter(%{user_id: nil}), do: nil
  defp inviter(actor), do: Accounts.get_user!(actor.user_id)

  defp parse_roles(roles, opts \\ [])

  defp parse_roles(roles, opts) when is_list(roles) do
    known = Map.new(Accounts.roles(), &{to_string(&1), &1})

    cond do
      not Enum.all?(roles, &Map.has_key?(known, &1)) -> {:error, :unknown_role}
      roles == [] and not Keyword.get(opts, :allow_none, false) -> {:error, :no_roles}
      true -> {:ok, Enum.map(roles, &known[&1])}
    end
  end

  defp parse_roles(_roles, _opts), do: {:error, :unknown_role}

  defp person_json(%{user: u, roles: roles, status: status, invite_expires_at: expires}) do
    %{
      id: u.id,
      name: u.name,
      email: u.email,
      roles: roles |> Enum.map(&to_string/1) |> Enum.sort(),
      status: status,
      invite_expires_at: if(status != :signed_in, do: expires)
    }
  end

  defp refuse(conn, _program, :no_roles),
    do: error(conn, :bad_request, "Choose at least one role.")

  defp refuse(conn, _program, :unknown_role), do: error(conn, :bad_request, "Unknown role.")

  defp refuse(conn, _program, :not_found),
    do: error(conn, :not_found, "That person isn't in this program.")

  defp refuse(conn, program, :last_admin),
    do:
      error(
        conn,
        :unprocessable_entity,
        "#{program.name} needs an admin. Make someone else an admin first."
      )

  # Neutral, so the reply doesn't confirm that the address has an account at another
  # school (one school per person for now).
  defp refuse(conn, _program, :other_organization),
    do:
      error(
        conn,
        :unprocessable_entity,
        "Couldn't invite that address. Ask them to use a different email."
      )

  defp refuse(conn, _program, %Ecto.Changeset{}),
    do: error(conn, :bad_request, "Enter a name and a valid email address.")

  defp error(conn, status, message), do: conn |> put_status(status) |> json(%{error: message})
end
