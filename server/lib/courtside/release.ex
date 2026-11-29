defmodule Courtside.Release do
  @moduledoc """
  Tasks for the production release, run with `bin/courtside eval`, where Mix isn't
  available. The boot script (`rel/overlays/bin/boot`) runs `migrate/0` and, on a new
  volume, `after_restore/0`.

      fly ssh console -C '/app/bin/courtside eval "Courtside.Release.create_organization(\\"Central High\\")"'

  Devices are managed with `bin/device` (`rel/overlays/bin/device`), which calls the
  device functions here.
  """

  import Ecto.Query

  alias Courtside.{Devices, Organizations, Repo}
  alias Courtside.Schema.Organization

  @app :courtside

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  @doc """
  Creates the organization the web app uses (one school). Programs, teams and seasons
  are then set up in the app.
  """
  def create_organization(name, id \\ Ecto.UUID.generate()) do
    with_repo(fn ->
      org = Organizations.create!(name, id)
      IO.puts("Created #{org.name} (#{org.id}).")
    end)
  end

  @doc """
  Gives every organization a new data id. Runs when the machine started on an empty
  volume: Litestream has just restored the database, maybe without its last few
  seconds of writes, so phones whose cursors are ahead of it must pull from scratch.
  On a brand-new database there are no organizations and it does nothing.
  """
  def after_restore do
    with_repo(fn ->
      ids = Repo.all(from o in Organization, select: o.id)
      Enum.each(ids, &Organizations.new_data_id!/1)
      IO.puts("New data id for #{length(ids)} organization(s).")
    end)
  end

  @doc """
  Creates a device and prints its link, which holds the token: opening it once sets
  up a phone. The token is shown only now. With one organization it's used;
  otherwise pass the organization's id.
  """
  def create_device(name, organization_id \\ nil) do
    with_repo(fn ->
      case pick_organization(organization_id) do
        {:error, message} ->
          fail(message)

        {:ok, org} ->
          {device, token} = Devices.create!(org, name)

          IO.puts("""
          Created #{device.name} (#{device.id}). Open this link on the phone, once:

            #{base_url()}/#token=#{token}

          Send it privately: anyone with the link can use Courtside as this phone.\
          """)
      end
    end)
  end

  @doc "Lists devices with when each last synced."
  def list_devices do
    with_repo(fn ->
      devices = Devices.list()
      if devices == [], do: IO.puts("No devices.")

      for d <- devices,
          do: IO.puts("#{d.id}  #{d.name}  (last used #{d.last_used_at})")
    end)
  end

  @doc "Revokes a device: its token stops working at once."
  def revoke_device(id) do
    with_repo(fn ->
      case Devices.revoke(id) do
        :ok -> IO.puts("Revoked #{id}.")
        {:error, :not_found} -> fail("No device #{id}.")
      end
    end)
  end

  # The organization a device is created in: the one given, or the only one there is.
  defp pick_organization(id) when id in [nil, ""] do
    case Repo.all(from o in Organization, select: o.id) do
      [org] -> {:ok, org}
      [] -> {:error, "Create an organization first (create_organization/1)."}
      _ -> {:error, "There's more than one organization; pass its id."}
    end
  end

  defp pick_organization(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Organization{} <- Repo.get(Organization, id) do
      {:ok, id}
    else
      _ -> {:error, "No organization #{id}."}
    end
  end

  # For bin/device: the message goes to stderr and the command exits with status 1.
  defp fail(message) do
    IO.puts(:stderr, message)
    System.halt(1)
  end

  # The app's public address, from the endpoint's url config (PHX_HOST in production).
  defp base_url do
    url = Application.get_env(@app, CourtsideWeb.Endpoint)[:url] || []
    scheme = url[:scheme] || "http"
    host = url[:host] || "localhost"

    port =
      case {scheme, url[:port]} do
        {"https", 443} -> ""
        {"http", 80} -> ""
        {_, nil} -> ""
        {_, port} -> ":#{port}"
      end

    "#{scheme}://#{host}#{port}"
  end

  defp with_repo(fun) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(Repo, fn _repo -> fun.() end)
    :ok
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_loaded(@app)
  end
end
