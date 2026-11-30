defmodule CourtsideWeb.SyncSocketTest do
  # Through the endpoint, so the socket's options are tested too: the channel tests
  # call connect/3 directly and would pass even if the token never reached it.
  use CourtsideWeb.ConnCase, async: true

  import Courtside.SyncHelpers

  defp open_socket(protocols) do
    build_conn()
    |> put_req_header("connection", "upgrade")
    |> put_req_header("upgrade", "websocket")
    |> put_req_header("sec-websocket-version", "13")
    |> put_req_header("sec-websocket-key", Base.encode64(:crypto.strong_rand_bytes(16)))
    |> put_req_header("sec-websocket-protocol", Enum.join(protocols, ", "))
    |> get("/socket/websocket?vsn=2.0.0")
  end

  # How the channels client's authToken option sends the token.
  defp token_protocol(token), do: "base64url.bearer.phx." <> Base.encode64(token, padding: false)

  test "the socket accepts the device token the channels client sends, and nothing else" do
    org = org!().org
    {_, token} = admin_device!(org)
    {_, pilot} = Courtside.Devices.create!(org, "Pilot phone")

    assert open_socket(["phoenix", token_protocol(token)]).status != 403
    assert open_socket(["phoenix", token_protocol(pilot)]).status == 403
    assert open_socket(["phoenix", token_protocol("nope")]).status == 403
    assert open_socket(["phoenix"]).status == 403
  end
end
