defmodule Courtside.SignIn do
  @moduledoc """
  Signing in by emailed code (docs/games-plan.md, "Signing in"). A user asks for a
  code, the server emails six digits, and the user types them into the app, which gets
  a device token for their organization in return. A link would open Safari, apart
  from the home-screen app's storage, so it would sign in the wrong place.

  Codes are valid for 10 minutes, work once, are stored only as a keyed hash, and allow
  5 tries; only the newest code for an email counts. At most 5 are sent per email
  per hour. Someone who can't sign in (no user, an expired invite, no roles) gets the
  same answer as everyone else, and nothing is sent, so the form doesn't reveal who has
  an account.
  """

  import Ecto.Query
  require Logger

  alias Courtside.{Accounts, Database, Devices, Mailer, Repo}
  alias Courtside.Schema.SignInCode

  @valid_minutes 10
  @max_attempts 5

  @doc """
  Emails a code to `email` if its user may sign in. `:ok` either way, so callers can't
  tell; `{:error, :mail_not_ready}` when the server can't send email (production
  without a Postmark key).
  """
  @spec request_code(String.t(), DateTime.t()) :: :ok | {:error, :mail_not_ready}
  def request_code(email, now \\ DateTime.utc_now(:second)) do
    email = normalize(email)

    if Application.get_env(:courtside, :mail_ready, true) do
      prune(now)

      # Counting and inserting in one writing transaction (run one at a time) keeps
      # parallel requests from getting past the hourly limit.
      {:ok, to_send} =
        Database.write_transaction(fn ->
          with true <- sent_this_hour(email, now) < max_per_hour(),
               {user, _org} <- signable(email, now) do
            code = new_code()

            Repo.insert!(%SignInCode{
              email: email,
              code_hash: hash(email, code),
              expires_at: DateTime.add(now, @valid_minutes, :minute),
              inserted_at: now
            })

            code_email(user, code)
          else
            _ -> nil
          end
        end)

      if to_send, do: deliver_later(to_send)
      :ok
    else
      {:error, :mail_not_ready}
    end
  end

  @doc """
  Checks `code` against the newest code for `email`. If it matches, the code is used
  up, the user's first sign-in is recorded, and a device is created for them in their
  organization, named for them ("Maria's phone"). Every check counts as a try, right
  or wrong.
  """
  @spec verify(String.t(), String.t(), DateTime.t()) ::
          {:ok, %{token: String.t(), device: Courtside.Schema.Device.t()}} | {:error, :invalid}
  def verify(email, code, now \\ DateTime.utc_now(:second)) do
    email = normalize(email)

    # The try is claimed before the comparison, in one statement, so parallel guesses
    # can't get past the limit; and outside any transaction, so it sticks.
    with %SignInCode{} = row <- newest_code(email),
         {1, _} <- claim_try(row, now),
         true <- matches?(row, email, code) do
      Repo.transaction(fn ->
        with {user, org} <- signable(email, now),
             {1, _} <- use_up(row, now) do
          user = Accounts.signed_in!(user, now)
          {device, token} = Devices.create!(org, device_name(user), user: user)
          %{token: token, device: device}
        else
          _ -> Repo.rollback(:invalid)
        end
      end)
    else
      _ -> {:error, :invalid}
    end
  end

  # Only the newest code counts, so an expired or used one doesn't let an older one in.
  defp newest_code(email) do
    Repo.one(
      from c in SignInCode,
        where: c.email == ^email,
        order_by: [desc: c.inserted_at, desc: c.id],
        limit: 1
    )
  end

  # Counts a try, if the code is still live and has tries left: {1, _} if it did.
  defp claim_try(row, now) do
    Repo.update_all(
      from(c in SignInCode,
        where:
          c.id == ^row.id and is_nil(c.used_at) and c.attempts < @max_attempts and
            c.expires_at > ^now
      ),
      inc: [attempts: 1]
    )
  end

  defp matches?(row, email, code),
    do:
      is_binary(code) and
        Plug.Crypto.secure_compare(hash(email, String.trim(code)), row.code_hash)

  # Marks the code used, unless a concurrent request already did.
  defp use_up(row, now) do
    Repo.update_all(from(c in SignInCode, where: c.id == ^row.id and is_nil(c.used_at)),
      set: [used_at: now]
    )
  end

  # The user who may sign in with this email, and their organization: invited (or
  # signed in before) and with a role or an organization to administer. Nil otherwise.
  defp signable(email, now) do
    with %{} = user <- Accounts.get_user_by_email(email),
         true <- Accounts.can_sign_in?(user, now),
         org when not is_nil(org) <- Accounts.organization_of(user) do
      {user, org}
    else
      _ -> nil
    end
  end

  defp sent_this_hour(email, now) do
    since = DateTime.add(now, -1, :hour)

    Repo.aggregate(
      from(c in SignInCode, where: c.email == ^email and c.inserted_at > ^since),
      :count
    )
  end

  # Codes per email per hour: 5, except in dev (config/dev.exs), where repeated test runs
  # sign the same dev user in.
  defp max_per_hour, do: Application.get_env(:courtside, :sign_in_codes_per_hour, 5)

  # Codes are kept a day, long enough to count them per hour, then deleted.
  defp prune(now),
    do: Repo.delete_all(from c in SignInCode, where: c.inserted_at < ^DateTime.add(now, -1, :day))

  # In the background, so every request answers alike and at once: waiting for Postmark
  # only for addresses that can sign in would tell them apart by timing. A refused
  # delivery is logged without the message, which holds the code.
  defp deliver_later(email) do
    Task.Supervisor.start_child(Courtside.MailTasks, fn ->
      case Mailer.deliver(email) do
        {:ok, _} -> :ok
        {:error, reason} -> Logger.warning("Couldn't email a sign-in code: #{inspect(reason)}")
      end
    end)
  end

  defp code_email(user, code) do
    Swoosh.Email.new(
      to: {user.name, user.email},
      from: Application.fetch_env!(:courtside, :mail_from),
      subject: "Your Courtside code: #{code}",
      text_body: """
      Your code to sign in to Courtside is #{code}.

      Type it into the app. It works once, for the next #{@valid_minutes} minutes.

      If you didn't ask for it, you can ignore this email.
      """
    )
  end

  defp device_name(user), do: "#{user.name |> String.split() |> List.first()}'s phone"

  defp new_code do
    <<n::unsigned-integer-size(32)>> = :crypto.strong_rand_bytes(4)
    n |> rem(1_000_000) |> Integer.to_string() |> String.pad_leading(6, "0")
  end

  # Keyed with the server's secret: a six-digit code has only a million values, so a
  # plain hash in a copied database would give it away.
  defp hash(email, code),
    do: :crypto.mac(:hmac, :sha256, secret(), email <> ":" <> code)

  defp secret,
    do: Application.fetch_env!(:courtside, CourtsideWeb.Endpoint)[:secret_key_base]

  defp normalize(email) when is_binary(email), do: email |> String.trim() |> String.downcase()
end
