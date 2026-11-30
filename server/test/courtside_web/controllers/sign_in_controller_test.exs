defmodule CourtsideWeb.SignInControllerTest do
  # Not async: two tests turn email off app-wide.
  use CourtsideWeb.ConnCase, async: false

  import Courtside.SyncHelpers
  import Courtside.SignInHelpers

  alias Courtside.Accounts

  setup do
    org = org!()
    {:ok, maria} = Accounts.create_user("maria@example.com", "Maria")
    :ok = Accounts.grant(maria, org.program, [:games])
    Accounts.invited!(maria)
    %{org: org}
  end

  test "asking for a code gives the same answer for any email; the code signs the phone in",
       %{org: org} do
    for email <- ["nobody@example.com", "maria@example.com"] do
      assert %{"status" => "Check your email."} =
               build_conn() |> post(~p"/api/sign-in/code", %{email: email}) |> json_response(200)
    end

    {_email, code} = emailed_code()
    refute_receive {:email, _}, 100

    org_id = org.org

    assert %{
             "token" => token,
             "device" => %{"name" => "Maria's phone", "organization_id" => ^org_id}
           } =
             build_conn()
             |> post(~p"/api/sign-in/verify", %{email: "maria@example.com", code: code})
             |> json_response(200)

    # The token works like any device's.
    assert %{"scope" => %{"roles" => %{}}} =
             build_conn()
             |> put_req_header("authorization", "Bearer " <> token)
             |> get(~p"/api/pull?client_id=#{uuid()}")
             |> json_response(200)
  end

  test "a wrong code, or a malformed request, is refused" do
    assert %{"error" => "That code didn't work. Check it, or ask for a new one."} =
             build_conn()
             |> post(~p"/api/sign-in/verify", %{email: "maria@example.com", code: "123456"})
             |> json_response(401)

    assert %{"error" => _} =
             build_conn() |> post(~p"/api/sign-in/code", %{}) |> json_response(400)

    assert %{"error" => _} =
             build_conn() |> post(~p"/api/sign-in/verify", %{email: "x"}) |> json_response(400)
  end

  test "without a way to send email, asking for a code says so" do
    mail_off()

    assert %{"error" => "Email isn't set up yet."} =
             build_conn()
             |> post(~p"/api/sign-in/code", %{email: "maria@example.com"})
             |> json_response(503)
  end

  test "without a sender address, or a blank one, asking for a code says email isn't set up" do
    for unset <- [&blank_sender/0, &no_sender/0] do
      unset.()

      assert %{"error" => "Email isn't set up yet."} =
               build_conn()
               |> post(~p"/api/sign-in/code", %{email: "maria@example.com"})
               |> json_response(503)
    end
  end
end
