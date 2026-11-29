defmodule CourtsideWeb.AppControllerTest do
  use CourtsideWeb.ConnCase, async: true

  test "the health check answers", %{conn: conn} do
    assert conn |> get("/api/health") |> response(200) == "ok"
  end

  test "an unknown API path is a JSON 404, not the web app", %{conn: conn} do
    assert %{"error" => "Not found."} = conn |> get("/api/nope") |> json_response(404)
    assert conn |> post("/api/nope", %{}) |> json_response(404)
  end

  test "every file in web/static is served as a file" do
    # Plug.Static serves only the names in static_paths; anything else gets the
    # web app's index.html, so a file left off the list is served as HTML.
    static = Path.expand("../../../../web/static", __DIR__)
    missing = File.ls!(static) -- CourtsideWeb.static_paths()
    assert missing == [], "add #{inspect(missing)} to CourtsideWeb.static_paths/0"
  end

  test "any other path is a route of the web app", %{conn: conn} do
    # The web build isn't in priv/static in tests, so this is the not-built message.
    assert conn |> get("/games/123") |> response(404) =~ "isn't built"
  end
end
