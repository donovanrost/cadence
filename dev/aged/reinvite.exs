Mix.install([:req, :jason])
Code.require_file("../seed/rest_client.exs", __DIR__)

# A restored snapshot keeps the pending console fixture invitation, but the dev mailbox lives in the
# server's memory and the restore restarted the server: the mail with its token is gone, and the
# crawl's prepare step reads that token. Withdraw and send the invitation again, through REST as the
# environment administrator. Idempotent (BUG-AU2-9 follow-up). Run by `dev/stack aged restore`.
defmodule AgedReinvite do
  import EarendilRestClient, only: [request!: 3, request!: 4, sign_in: 3]

  @email "qa-console-pending@example.invalid"

  def run do
    base = System.get_env("BASE_URL") || "http://127.0.0.1:#{System.get_env("PORT", "4001")}"

    [organization_id | _] =
      File.read!(System.fetch_env!("SEED_IDS")) |> String.split("\n", trim: true)

    {client, _} =
      sign_in(
        base,
        System.fetch_env!("CADENCE_ADMIN_EMAIL"),
        System.fetch_env!("CADENCE_ADMIN_PASSWORD")
      )

    path = "/organizations/#{organization_id}"
    {client, directory} = request!(client, :get, path <> "/people")

    client =
      case Enum.find(
             directory["invitations"],
             &(&1["email"] == @email and &1["status"] == "pending")
           ) do
        nil ->
          client

        pending ->
          {client, _} = request!(client, :delete, path <> "/invitations/#{pending["id"]}")
          client
      end

    {_client, _} =
      request!(client, :post, path <> "/invitations", %{email: @email, role: "member"})

    IO.puts("console fixture invitation sent again")
  end
end

AgedReinvite.run()
