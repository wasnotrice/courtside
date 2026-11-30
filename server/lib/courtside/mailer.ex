defmodule Courtside.Mailer do
  @moduledoc """
  Sends email (sign-in codes, invites) through the adapter the environment configures:
  Postmark in production, a local mailbox in dev, the test adapter in tests.
  """
  use Swoosh.Mailer, otp_app: :courtside

  require Logger

  @doc "Whether email can be sent: false in production until Postmark is set up."
  def ready?, do: Application.get_env(:courtside, :mail_ready, true)

  @doc "The sender, a placeholder until the sending domain is chosen."
  def from, do: Application.fetch_env!(:courtside, :mail_from)

  @doc """
  Sends `email` in the background, so a request answers at once and alike whether or
  not anything was sent. A refused delivery is logged by `what` only, never its body,
  which may hold a sign-in code.
  """
  def deliver_later(%Swoosh.Email{} = email, what) do
    Task.Supervisor.start_child(Courtside.MailTasks, fn ->
      case deliver(email) do
        {:ok, _} -> :ok
        {:error, reason} -> Logger.warning("Couldn't email #{what}: #{inspect(reason)}")
      end
    end)

    :ok
  end
end
