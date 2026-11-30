defmodule Courtside.Mailer do
  @moduledoc """
  Sends email (sign-in codes, invites) through the adapter the environment configures:
  Postmark in production, a local mailbox in dev, the test adapter in tests.
  """
  use Swoosh.Mailer, otp_app: :courtside

  require Logger

  @doc """
  Whether email can be sent: in production, only once Postmark's key and the sender
  address (MAIL_FROM_ADDRESS) are both set.
  """
  def ready?,
    do: Application.get_env(:courtside, :mail_ready, true) and sender?()

  # A blank address counts as none: Postmark would refuse every message.
  defp sender? do
    case Application.get_env(:courtside, :mail_from) do
      {_name, address} when is_binary(address) -> String.trim(address) != ""
      _ -> false
    end
  end

  @doc "The sender: MAIL_FROM_ADDRESS in production, an example address in dev and tests."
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
