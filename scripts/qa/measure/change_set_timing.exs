defmodule CadenceWeb.Scaling.TransportBoundTimingTest do
  @moduledoc """
  R136 (QA-13401), from R134's harness: how long staging N transport ops into a set and previewing
  that set take. A diagnostic: it prints and asserts nothing about time (no ceilings).

      cp scripts/qa/measure/change_set_timing.exs apps/cadence_web/test/cadence_web/scaling/transport_bound_timing_test.exs
      cd apps/cadence_web && mix test test/cadence_web/scaling/transport_bound_timing_test.exs --include timing
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ChangeSets.{ChangeRow, OpRow}
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @moduletag :timing
  @moduletag timeout: 3_600_000

  @runs [
    {:create, 100},
    {:create, 500},
    {:create, 1_000},
    {:update, 500},
    {:update, 1_000},
    {:delete, 500},
    {:delete, 1_000}
  ]

  setup_all do
    # Earlier runs of this harness (and of the scaling tests) leave committed listen claims; a
    # listen endpoint is one mission's, so the timing worlds start with none.
    Repo.query!("DELETE FROM ground_network.comms_transports")
    Repo.query!("DELETE FROM ground_network.contact_provider_profiles")
    %{world: ScalingWorlds.mission(spacecraft: 500)}
  end

  test "stage and preview at N transport ops", %{world: world} do
    {:ok, load} = {:ok, System.cmd("sh", ["-c", "uptime"]) |> elem(0) |> String.trim()}
    IO.puts("R136 load: #{load}")

    for {{shape, n}, window} <- Enum.with_index(@runs) do
      base = 2_000 + window * 1_000
      seeded = if shape == :create, do: [], else: seed(world, n, base)
      {set_id, stage_ms} = fill(world, shape, n, seeded, base)
      preview_ms = for _ <- 1..6, do: time(fn -> preview(world, set_id) end)

      IO.puts(
        "R136 #{shape} N=#{n} last_stage_call=#{stage_ms}ms preview_p50=#{p50(preview_ms)}ms max=#{Enum.max(preview_ms)}ms all=#{inspect(preview_ms)}"
      )

      discard(world, set_id)
    end
  end

  # n transports on distinct ports, each its own.
  defp seed(world, n, base) do
    for i <- 1..n do
      id = "tt-seed-#{System.unique_integer([:positive])}"

      transport =
        Transport.new(%{
          transport_id: id,
          mission_id: world.mission.mission_id,
          display_name: "Seeded #{i}",
          origin: :direct,
          transport_kind: :tcp_socket,
          direction_capability: :inbound,
          configuration: listen(base + i)
        })

      {:ok, _} = Transports.persist_transport(world.org.organization_id, transport)
      id
    end
  end

  defp ops(_world, :create, n, _seeded, base) do
    for i <- 1..n,
        do: %{
          "kind" => "transport",
          "action" => "create",
          "document" => %{"display_name" => "New #{i}", "configuration" => listen(base + i)}
        }
  end

  defp ops(_world, :update, _n, seeded, _base) do
    for id <- seeded,
        do: %{
          "kind" => "transport",
          "action" => "update",
          "entity_id" => id,
          "changes" => [%{"path" => "display_name", "value" => "Renamed " <> id}]
        }
  end

  defp ops(_world, :delete, _n, seeded, _base) do
    for id <- seeded, do: %{"kind" => "transport", "action" => "delete", "entity_id" => id}
  end

  # A run's transports take a window of 1,000 ports of their own (a listen endpoint is one
  # mission's, so windows must not overlap: reset the test database, `mix db.setup.test` in
  # apps/cadence, if reruns run out of windows).
  defp listen(port) do
    %{
      "mode" => "listen",
      "direction_capability" => "inbound",
      "host" => "127.0.0.1",
      "port" => port,
      "framing_mode" => "fixed_size",
      "frame_size" => 64,
      "expected_peer_addresses" => ["127.0.0.1/32"]
    }
  end

  defp fill(world, shape, n, seeded, base) do
    world
    |> ops(shape, n, seeded, base)
    |> Enum.chunk_every(500)
    |> Enum.reduce({nil, 0}, fn chunk, _acc ->
      {ms, response} =
        timed(fn ->
          post(world.conn, world.base <> "/config/stage", %{"summary" => "T", "ops" => chunk})
        end)

      body = json_response(response, 201)
      {body["data"]["change_set_id"], ms}
    end)
  end

  defp preview(world, set_id),
    do:
      world.conn
      |> post(world.base <> "/config/change-sets/#{set_id}/preview", %{})
      |> json_response(200)

  defp discard(_world, set_id) do
    Repo.delete_all(OpRow)
    Repo.delete_all(ChangeRow)
    Repo.query!("DELETE FROM fleet.mission_config_change_sets WHERE change_set_id = $1", [set_id])
  end

  defp time(fun), do: elem(timed(fun), 0)

  defp timed(fun) do
    {us, value} = :timer.tc(fun)
    {div(us, 1000), value}
  end

  defp p50(list), do: list |> Enum.sort() |> Enum.at(div(length(list), 2))
end
