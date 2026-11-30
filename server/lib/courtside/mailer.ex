defmodule Courtside.Mailer do
  @moduledoc "Sends email (sign-in codes) through the adapter the environment configures."
  use Swoosh.Mailer, otp_app: :courtside
end
