defmodule CourtsideWeb.Router do
  use CourtsideWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :device do
    plug CourtsideWeb.Plugs.DeviceAuth
  end

  scope "/api", CourtsideWeb do
    pipe_through :api

    get "/health", AppController, :health

    # How a phone gets a device token.
    post "/sign-in/code", SignInController, :code
    post "/sign-in/verify", SignInController, :verify
  end

  # Dev only: the emails the server sent (sign-in codes), at /dev/mailbox.
  if Application.compile_env(:courtside, :dev_routes) do
    scope "/dev" do
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  # Everything else needs a device token, and works in the token's organization.
  scope "/api", CourtsideWeb do
    pipe_through [:api, :device]

    post "/push", SyncController, :push
    get "/pull", SyncController, :pull
    get "/history", SyncController, :history
    get "/device", DeviceController, :show
    get "/account", AccountController, :show
    patch "/devices/:id", AccountController, :rename
    delete "/devices/:id", AccountController, :revoke

    # A program's people and devices, for its admins.
    get "/programs/:program_id/people", PeopleController, :index
    post "/programs/:program_id/people", PeopleController, :create
    put "/programs/:program_id/people/:user_id", PeopleController, :update
    post "/programs/:program_id/people/:user_id/invite", PeopleController, :resend
    get "/programs/:program_id/devices", PeopleController, :devices
  end

  # Anything else under /api is a JSON 404, not the web app.
  scope "/api", CourtsideWeb do
    pipe_through :api
    match :*, "/*path", AppController, :not_found
  end

  # Every other GET is a route of the web app.
  scope "/", CourtsideWeb do
    get "/*path", AppController, :index
  end
end
