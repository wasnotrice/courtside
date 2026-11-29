defmodule CourtsideWeb.SignInController do
  @moduledoc """
  Signing in by emailed code (`Courtside.SignIn`). Reached without a device token: it's
  how a phone gets one.
  """
  use CourtsideWeb, :controller

  alias Courtside.SignIn

  @doc "Emails a code if the address may sign in. The answer is the same either way."
  def code(conn, %{"email" => email}) when is_binary(email) do
    case SignIn.request_code(email) do
      :ok -> json(conn, %{status: "Check your email."})
      {:error, :mail_not_ready} -> error(conn, :service_unavailable, "Email isn't set up yet.")
    end
  end

  def code(conn, _params), do: error(conn, :bad_request, "Send email.")

  @doc "Trades a code for a device token, its device and organization."
  def verify(conn, %{"email" => email, "code" => code})
      when is_binary(email) and is_binary(code) do
    case SignIn.verify(email, code) do
      {:ok, %{token: token, device: device}} ->
        json(conn, %{
          token: token,
          device: %{id: device.id, name: device.name, organization_id: device.organization_id}
        })

      {:error, :invalid} ->
        error(conn, :unauthorized, "That code didn't work. Check it, or ask for a new one.")
    end
  end

  def verify(conn, _params), do: error(conn, :bad_request, "Send email and code.")

  defp error(conn, status, message), do: conn |> put_status(status) |> json(%{error: message})
end
