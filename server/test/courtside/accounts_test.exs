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

  describe "managing a program's people" do
    setup %{org: org} do
      {:ok, coach} = Accounts.create_user("coach@example.com", "Coach Kim")
      :ok = Accounts.grant(coach, org.program, [:admin, :coach])
      %{coach: coach}
    end

    test "setting someone's roles replaces them; no roles removes them from the program",
         %{org: org} do
      {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
      :ok = Accounts.grant(maria, org.program, [:games])

      assert :ok = Accounts.set_roles(maria, org.program, [:practice, :coach])
      assert Accounts.scope(maria, org.org).roles[org.program] == MapSet.new([:practice, :coach])

      assert :ok = Accounts.set_roles(maria, org.program, [])
      assert Accounts.scope(maria, org.org).roles == %{}
    end

    test "a program can't lose its last admin, unless an organization admin exists",
         %{org: org, coach: coach} do
      assert {:error, :last_admin} = Accounts.set_roles(coach, org.program, [:coach])
      assert {:error, :last_admin} = Accounts.set_roles(coach, org.program, [])

      {:ok, ana} = Accounts.create_user("ana@example.com", "Ana")
      :ok = Accounts.make_org_admin(ana, org.org)
      assert :ok = Accounts.set_roles(coach, org.program, [:coach])
    end

    test "inviting adds the person with their roles, starts their 7 days, and emails them",
         %{org: org, coach: coach} do
      assert {:ok, maria} =
               Accounts.invite(coach, org.program, "Maria@Example.com", "Maria O'Neil", [:games])

      assert maria.email == "maria@example.com"
      assert Accounts.can_sign_in?(maria)
      assert Accounts.scope(maria, org.org).roles[org.program] == MapSet.new([:games])

      assert_receive {:email, email}, 1_000
      assert email.to == [{"Maria O'Neil", "maria@example.com"}]
      assert email.text_body =~ "Coach Kim"
      assert email.text_body =~ "Girls' basketball"
      assert email.text_body =~ "Add to Home Screen"

      # Inviting someone who's already a user adds roles and keeps their name.
      assert {:ok, again} =
               Accounts.invite(coach, org.program, "maria@example.com", "M", [:practice])

      assert again.name == "Maria O'Neil"
      assert Accounts.scope(again, org.org).roles[org.program] == MapSet.new([:games, :practice])
    end

    test "an invite is refused without roles, or for someone in another organization",
         %{org: org, coach: coach} do
      assert {:error, :no_roles} = Accounts.invite(coach, org.program, "x@example.com", "X", [])

      other = org!("Other High")
      {:ok, ben} = Accounts.create_user("ben@example.com", "Ben")
      :ok = Accounts.grant(ben, other.program, [:coach])

      assert {:error, :other_organization} =
               Accounts.invite(coach, org.program, "ben@example.com", "Ben", [:games])
    end

    test "resending an invite restarts the 7 days and emails again", %{org: org, coach: coach} do
      {:ok, maria} = Accounts.invite(coach, org.program, "maria@example.com", "Maria", [:games])
      assert_receive {:email, _}, 1_000
      Accounts.invited!(maria, DateTime.add(DateTime.utc_now(:second), -8, :day))
      refute Accounts.can_sign_in?(Accounts.get_user!(maria.id))

      assert :ok = Accounts.resend_invite(coach, org.program, Accounts.get_user!(maria.id))

      assert {:error, :signed_in} =
               Accounts.resend_invite(coach, org.program, Accounts.signed_in!(coach))

      assert Accounts.can_sign_in?(Accounts.get_user!(maria.id))
      assert_receive {:email, _}, 1_000
    end

    test "lists the program's people with their roles and whether they've signed in",
         %{org: org, coach: coach} do
      {:ok, _} = Accounts.invite(coach, org.program, "maria@example.com", "Maria", [:games])
      Accounts.signed_in!(coach)

      assert [
               %{user: %{name: "Coach Kim"}, roles: [:admin, :coach], status: :signed_in},
               %{
                 user: %{name: "Maria"},
                 roles: [:games],
                 status: :invited,
                 invite_expires_at: %DateTime{}
               }
             ] = Accounts.people(org.program)
    end
  end
end
