# Prints the action queue and the counts of the aged mission (to compare before and after the stack
# has run for a while: the product must not raise new attention from the aged rows).
Mix.install([:req, :jason])
Code.require_file("../seed/rest_client.exs", __DIR__)
root = Path.expand("../..", __DIR__)

[org, mission] =
  root |> Path.join("var/stack/seed.ids") |> File.read!() |> String.split("\n", trim: true)

{client, _} =
  EarendilRestClient.sign_in(
    System.fetch_env!("BASE_URL"),
    System.fetch_env!("CADENCE_ADMIN_EMAIL"),
    System.fetch_env!("CADENCE_ADMIN_PASSWORD")
  )

{client, _} = EarendilRestClient.select_organization(client, org)
{client, queue} = EarendilRestClient.request!(client, :get, "/missions/#{mission}/action-queue")
{_client, counts} = EarendilRestClient.request!(client, :get, "/missions/#{mission}/counts")
items = queue["items"] || []
by_kind = items |> Enum.frequencies_by(&(&1["source"] || &1["kind"] || "?")) |> Enum.sort()
IO.puts(Jason.encode!(%{items: length(items), by_source: Map.new(by_kind), counts: counts}))
