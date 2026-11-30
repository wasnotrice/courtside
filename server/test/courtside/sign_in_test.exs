defmodule Courtside.SignInTest do
  # Not async: one test turns email off app-wide.
  use Courtside.DataCase, async: false

  import Courtside.SyncHelpers
  import Courtside.SignInHelpers
  import ExUnit.CaptureLog

  alias Courtside.{Accounts, Devices, SignIn}

  setup do
    org = org!()
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria O'Neil")
    :ok = Accounts.grant(maria, org.program, [:games])
    maria = Accounts.invited!(maria)
    %{org: org, maria: maria}
  end

  test "an invited user gets a code by email and trades it for a device of theirs",
       %{org: org, maria: maria} do
    assert :ok = SignIn.request_code(" Maria@Example.com ")
    {email, code} = emailed_code()
    assert email.to == [{"Maria O'Neil", "maria@example.com"}]
    assert email.subject =~ code

    assert {:ok, %{token: token, device: device}} = SignIn.verify("maria@example.com", code)
    assert device.name == "Maria's phone"
    assert device.organization_id == org.org
    assert {:ok, %{id: id, user_id: user_id}} = Devices.authenticate(token)
    assert id == device.id and user_id == maria.id
    assert Accounts.get_user!(maria.id).signed_in_at
  end

  test "a code works once, and dies after 5 wrong tries" do
    :ok = SignIn.request_code("maria@example.com")
    {_email, code} = emailed_code()
    assert {:ok, _} = SignIn.verify("maria@example.com", code)
    assert {:error, :invalid} = SignIn.verify("maria@example.com", code)

    :ok = SignIn.request_code("maria@example.com")
    {_email, code} = emailed_code()
    wrong = if code == "000000", do: "000001", else: "000000"
    for _ <- 1..5, do: assert({:error, :invalid} = SignIn.verify("maria@example.com", wrong))
    assert {:error, :invalid} = SignIn.verify("maria@example.com", code)
  end

  test "a code expires after 10 minutes" do
    now = DateTime.utc_now(:second)
    :ok = SignIn.request_code("maria@example.com", now)
    {_email, code} = emailed_code()

    assert {:error, :invalid} =
             SignIn.verify("maria@example.com", code, DateTime.add(now, 10, :minute))
  end

  test "someone who can't sign in gets the same answer, and nothing is sent", %{org: org} do
    assert :ok = SignIn.request_code("nobody@example.com")

    {:ok, late} = Accounts.create_user("late@example.com", "Late")
    :ok = Accounts.grant(late, org.program, [:games])
    Accounts.invited!(late, DateTime.add(DateTime.utc_now(:second), -8, :day))
    assert :ok = SignIn.request_code("late@example.com")

    {:ok, roleless} = Accounts.create_user("roleless@example.com", "Roleless")
    Accounts.invited!(roleless)
    assert :ok = SignIn.request_code("roleless@example.com")

    refute_receive {:email, _}, 100
  end

  test "at most 5 codes go to an email in an hour" do
    now = DateTime.utc_now(:second)

    for i <- 0..4 do
      :ok = SignIn.request_code("maria@example.com", DateTime.add(now, i, :minute))
      assert_receive {:email, _}, 1_000
    end

    assert :ok = SignIn.request_code("maria@example.com", DateTime.add(now, 10, :minute))
    refute_receive {:email, _}, 100

    :ok = SignIn.request_code("maria@example.com", DateTime.add(now, 61, :minute))
    assert_receive {:email, _}, 1_000
  end

  test "without a way to send email, asking for a code is refused" do
    mail_off()

    assert {:error, :mail_not_ready} = SignIn.request_code("maria@example.com")
    refute_receive {:email, _}, 100
  end

  test "a refused delivery doesn't fail the request, and the log doesn't show the code" do
    mail_failing()

    log =
      capture_log(fn ->
        assert :ok = SignIn.request_code("maria@example.com")
        await_deliveries()
      end)

    assert log =~ "Couldn't email a sign-in code"
    refute log =~ ~r/\b\d{6}\b/
  end
end
