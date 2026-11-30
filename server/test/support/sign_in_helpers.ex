defmodule Courtside.SignInHelpers do
  @moduledoc "Helpers for sign-in tests: emailed codes, and email being off or failing."

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "The code from the next email sent to this test (emails go out in the background)."
  def emailed_code do
    assert_receive {:email, email}, 1_000
    [code] = Regex.run(~r/\b\d{6}\b/, email.text_body)
    {email, code}
  end

  @doc "Waits for every email still being sent in the background."
  def await_deliveries do
    for pid <- Task.Supervisor.children(Courtside.MailTasks) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, _, _}, 1_000
    end

    :ok
  end

  @doc "Turns email off app-wide for this test, as in production without a Postmark key."
  def mail_off do
    Application.put_env(:courtside, :mail_ready, false)
    on_exit(fn -> Application.delete_env(:courtside, :mail_ready) end)
  end

  @doc "Removes the sender address for this test, as in production without MAIL_FROM_ADDRESS."
  def no_sender do
    original = Application.fetch_env!(:courtside, :mail_from)
    Application.delete_env(:courtside, :mail_from)
    on_exit(fn -> Application.put_env(:courtside, :mail_from, original) end)
  end

  @doc "Makes the sender address blank for this test, as with MAIL_FROM_ADDRESS set to \"\"."
  def blank_sender do
    original = Application.fetch_env!(:courtside, :mail_from)
    Application.put_env(:courtside, :mail_from, {"Courtside", " "})
    on_exit(fn -> Application.put_env(:courtside, :mail_from, original) end)
  end

  @doc "Makes every delivery fail for this test, as when Postmark refuses a message."
  def mail_failing do
    original = Application.fetch_env!(:courtside, Courtside.Mailer)
    Application.put_env(:courtside, Courtside.Mailer, adapter: Courtside.SignInHelpers.Refusing)
    on_exit(fn -> Application.put_env(:courtside, Courtside.Mailer, original) end)
  end

  defmodule Refusing do
    @moduledoc false
    use Swoosh.Adapter
    def deliver(_email, _config), do: {:error, {422, %{"Message" => "Inactive recipient"}}}
  end
end
