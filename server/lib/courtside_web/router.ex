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
  end

  # Everything else needs a device token, and works in the token's organization.
  scope "/api", CourtsideWeb do
    pipe_through [:api, :device]

    post "/push", SyncController, :push
    get "/pull", SyncController, :pull
    get "/history", SyncController, :history
    get "/device", DeviceController, :show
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
