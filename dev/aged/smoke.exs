# REST smoke of the product reading the aged history: each endpoint answers 200 with the shape the
# console decodes, and the aged data shows (counts above the thresholds the build promises).
# Usage: MIX_INSTALL_DIR=var/stack/mix-install mise exec -- elixir dev/aged/smoke.exs [--json OUT]
Mix.install([:req, :jason])
Code.require_file("../seed/rest_client.exs", __DIR__)

defmodule AgedSmoke do
  @moduledoc false

  def run(args) do
    root = Path.expand("../..", __DIR__)

    [org, mission] =
      root |> Path.join("var/stack/seed.ids") |> File.read!() |> String.split("\n", trim: true)

    base = System.fetch_env!("BASE_URL")

    {client, _} =
      EarendilRestClient.sign_in(
        base,
        System.fetch_env!("CADENCE_ADMIN_EMAIL"),
        System.fetch_env!("CADENCE_ADMIN_PASSWORD")
      )

    {client, _} = EarendilRestClient.select_organization(client, org)
    prefix = "/missions/#{mission}"

    manifest =
      root |> Path.join("var/aged/work/build-manifest.json") |> File.read!() |> Jason.decode!()

    {:ok, history_end, _} = DateTime.from_iso8601(manifest["history_end"] <> "Z")
    from = history_end |> DateTime.add(-6 * 86_400, :second) |> DateTime.to_iso8601()

    # The compare range is the first aged revision against the one before it: it nets to a change at
    # every build length (revisions 5 and 6 are an apply-and-revert pair in a 15-day world; BUG-MS3-5).
    first_revision =
      root
      |> Path.join("dev/aged/profile.json")
      |> File.read!()
      |> Jason.decode!()
      |> get_in(["configuration", "first_revision"])

    compare = "/config/compare?from=#{first_revision - 1}&to=#{first_revision}"
    window = "from=#{from}&to=#{DateTime.to_iso8601(history_end)}"

    checks =
      [
        {"events", "/events?limit=50", &count_at(&1, ["events"]), 1},
        {"alarm episodes active", "/alarm-episodes?state=active", &count_at(&1, ["episodes"]), 1},
        {"alarm episodes cleared", "/alarm-episodes?state=cleared&limit=50",
         &count_at(&1, ["episodes"]), 1},
        {"passes (history window)", "/passes?#{window}&limit=50", &count_at(&1, ["passes"]), 1},
        {"command groups", "/command-groups", &count_at(&1, ["groups"]), 1},
        {"contact plans", "/contact-plans", &count_at(&1, ["plans"]), 1},
        {"requirements", "/contact-planning/requirements", &count_at(&1, ["requirements"]), 1},
        {"config revisions", "/config/revisions", &count_at(&1, ["revisions"]), 5},
        {"revision detail", "/config/revisions/5", &count_at(&1, ["entries"]), 1},
        {"config compare", compare, &count_at(&1, ["entries"]), 1}
      ] ++ dynamic(client, prefix)

    results =
      for {name, path, counter, minimum} <- checks do
        t = System.monotonic_time(:millisecond)

        result =
          try do
            {_c, body} = EarendilRestClient.request!(client, :get, prefix <> path)
            n = counter.(body)
            elapsed = System.monotonic_time(:millisecond) - t
            %{name: name, path: path, ok: is_integer(n) and n >= minimum, count: n, ms: elapsed}
          rescue
            error ->
              elapsed = System.monotonic_time(:millisecond) - t
              %{name: name, path: path, ok: false, error: Exception.message(error), ms: elapsed}
          end

        IO.puts(
          "#{if result.ok, do: "ok  ", else: "FAIL"} #{String.pad_trailing(name, 18)} #{inspect(Map.drop(result, [:name]))}"
        )

        result
      end

    case args do
      ["--json", out] -> File.write!(out, Jason.encode!(results, pretty: true))
      _ -> :ok
    end

    if Enum.any?(results, &(not &1.ok)), do: System.halt(1)
  end

  # Checks that need an id the first reads return: a plan's detail, a group's events, a pass with a
  # provider change in its history.
  defp dynamic(client, prefix) do
    first = fn path, keys ->
      {_c, body} = EarendilRestClient.request!(client, :get, prefix <> path)
      get_in(body, keys)
    end

    plan = first.("/contact-plans", ["plans", Access.at(0), "id"])
    group = first.("/command-groups", ["groups", Access.at(0), "id"])

    [
      {"plan detail", "/contact-plans/#{plan}", &count_at(&1, ["passes"]), 1},
      {"group events", "/command-groups/#{group}/events", &count_at(&1, ["events"]), 1}
    ]
  end

  defp count_at(body, path) do
    case get_in(body, path) do
      list when is_list(list) -> length(list)
      other -> other
    end
  end
end

AgedSmoke.run(System.argv())
