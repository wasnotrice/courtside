defmodule Courtside.AccountsTest do
  use Courtside.DataCase, async: true

  import Courtside.SyncHelpers

  alias Courtside.Accounts

  setup do
    %{org: org!()}
  end

  test "a user granted roles in a program holds them there, and nowhere else", %{org: org} do
    {:ok, maria} = Accounts.create_user("Maria@Example.com ", "Maria")
    assert maria.email == "maria@example.com"

    :ok = Accounts.grant(maria, org.program, [:games, :practice])

    assert %{org_admin: false, roles: roles} = Accounts.scope(maria, org.org)
    assert roles == %{org.program => MapSet.new([:games, :practice])}
  end

  test "any change to a user's roles gives them a new scope id", %{org: org} do
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    scopes = [maria.scope_id]

    :ok = Accounts.grant(maria, org.program, [:games])
    scopes = [Accounts.get_user!(maria.id).scope_id | scopes]

    :ok = Accounts.revoke(maria, org.program, [:games])
    scopes = [Accounts.get_user!(maria.id).scope_id | scopes]

    assert scopes |> Enum.uniq() |> length() == 3
  end

  test "losing their last role in the organization revokes the user's devices there",
       %{org: org} do
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    :ok = Accounts.grant(maria, org.program, [:games, :practice])
    {_, token} = Courtside.Devices.create!(org.org, "Maria's phone", user: maria)

    :ok = Accounts.revoke(maria, org.program, [:games])
    assert {:ok, _} = Courtside.Devices.authenticate(token)

    :ok = Accounts.revoke(maria, org.program, [:practice])
    assert :error = Courtside.Devices.authenticate(token)
    assert Accounts.scope(maria, org.org).roles == %{}
  end

  test "a user belongs to one organization: roles elsewhere are refused", %{org: org} do
    other = org!("Other High")
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    :ok = Accounts.grant(maria, org.program, [:coach])

    assert {:error, :other_organization} = Accounts.grant(maria, other.program, [:coach])
    assert {:error, :other_organization} = Accounts.make_org_admin(maria, other.org)
    assert Accounts.scope(maria, other.org).roles == %{}
  end

  test "an organization admin is marked as one, with a new scope id", %{org: org} do
    {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
    :ok = Accounts.make_org_admin(ana, org.org)

    assert %{org_admin: true, roles: %{}} = Accounts.scope(ana, org.org)
    refute Accounts.get_user!(ana.id).scope_id == ana.scope_id
  end

  test "an invite lets someone sign in for 7 days, until they first sign in" do
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    now = ~U[2026-12-01 12:00:00Z]
    days = fn n -> DateTime.add(now, n, :day) end

    refute Accounts.can_sign_in?(maria, now)

    maria = Accounts.invited!(maria, now)
    assert Accounts.can_sign_in?(maria, days.(7))
    refute Accounts.can_sign_in?(maria, DateTime.add(days.(7), 1, :second))

    # A resend restarts the 7 days.
    maria = Accounts.invited!(maria, days.(10))
    assert Accounts.can_sign_in?(maria, days.(16))

    # Once they've signed in, the invite no longer matters.
    maria = Accounts.signed_in!(maria, days.(11))
    assert Accounts.can_sign_in?(maria, days.(400))
  end

  test "lists users by email, with their roles by program name and organization admins",
       %{org: org} do
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
    :ok = Accounts.grant(maria, org.program, [:games, :coach])
    :ok = Accounts.make_org_admin(ana, org.org)

    assert [
             %{user: %{email: "ana@example.com"}, org_admin: true, roles: []},
             %{
               user: %{email: "maria@example.com"},
               org_admin: false,
               roles: [{"Girls' basketball", [:coach, :games]}]
             }
           ] = Accounts.list_users()
  end
end
