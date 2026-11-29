# Seeds the dev database with one organization, one program and one team, and a
# device whose token is fixed, so dev phones and the e2e tests can open
# https://localhost:5173/#token=dev-phone-token. Never use this in production.
#
#     mix run priv/repo/seeds.exs
#
# Running it again does nothing.

alias Courtside.{Devices, Organizations, Repo, Sync}
alias Courtside.Schema.Organization

org = "c0000000-0000-4000-8000-000000000001"
program = "c0000000-0000-4000-8000-000000000002"
team = "c0000000-0000-4000-8000-000000000003"

dev_token = "dev-phone-token"

unless Repo.get(Organization, org) do
  Organizations.create!("Courtside High", org)
  {device, _} = Devices.create!(org, "Dev phone", token: dev_token)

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
end

IO.puts("Set up a dev phone by opening https://localhost:5173/#token=#{dev_token}")
