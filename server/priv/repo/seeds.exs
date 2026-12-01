# Seeds the dev database with one organization, one program and one team, a dev user
# with every role (dev@example.com, an organization admin who can always sign in;
# codes appear at http://localhost:4000/dev/mailbox), and that user's device with a
# fixed token, so dev phones and the e2e tests can open
# https://localhost:5173/#token=dev-phone-token. A second user, dev-admin@example.com,
# is an organization admin with no program roles (device token dev-admin-token).
# Never use this in production.
#
#     mix run priv/repo/seeds.exs
#
# Running it again adds only what's missing.

alias Courtside.{Accounts, Devices, Organizations, Repo, Sync}
alias Courtside.Schema.Organization

org = "c0000000-0000-4000-8000-000000000001"
program = "c0000000-0000-4000-8000-000000000002"
team = "c0000000-0000-4000-8000-000000000003"

dev_token = "dev-phone-token"

unless Repo.get(Organization, org) do
  Organizations.create!("Courtside High", org)
  {:ok, dev} = Accounts.create_user("dev@example.com", "Dev Coach")
  :ok = Accounts.make_org_admin(dev, org)
  dev |> Accounts.invited!() |> Accounts.signed_in!()
  {device, _} = Devices.create!(org, "Dev phone", token: dev_token, user: dev)

  # Through push, so the rows get versions like any other change.
  {:ok, %{rejections: []}} =
    Sync.push(
      org,
      "seed",
      [
        %{
          "id" => 1,
          "name" => "program.put",
          "args" => %{"id" => program, "name" => "Girls' basketball", "sport" => "basketball"}
        },
        %{
          "id" => 2,
          "name" => "team.put",
          "args" => %{"id" => team, "program_id" => program, "name" => "Varsity"}
        }
      ],
      device.id
    )

  # Creating the program made the dev user its admin and coach; add the rest.
  :ok = Accounts.grant(dev, program, [:games, :practice])
end

# A second user for the e2e tests: an organization admin with no program roles, who
# must still be able to start games and practices (an organization admin is a coach in
# every program).
unless Accounts.get_user_by_email("dev-admin@example.com") do
  {:ok, admin} = Accounts.create_user("dev-admin@example.com", "Dev Org Admin")
  :ok = Accounts.make_org_admin(admin, org)
  admin |> Accounts.invited!() |> Accounts.signed_in!()
  {_device, _} = Devices.create!(org, "Dev admin phone", token: "dev-admin-token", user: admin)
end

IO.puts("Set up a dev phone by opening https://localhost:5173/#token=#{dev_token},")
IO.puts("or sign in as dev@example.com with the code from http://localhost:4000/dev/mailbox.")
