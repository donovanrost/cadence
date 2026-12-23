defmodule CadenceWeb.Scaling.TransportRunReadsTest do
  @moduledoc """
  QA-MS3b03 (R148): a preview of N transport updates or deletes reads each named transport's
  document once, not once for the labels' run, once for the lock step, once for the run and once
  more for each reader that wants the transport's station. The full rows of the transports table
  (a transport's whole document, as `load_batch` reads it) are counted from the statements' own
  row counts at 10 and 40 ops: per op they stay at one. The version check after the locks reads
  version numbers only, the stations' readers read stations only, and the listen claims read the
  one column they need (QA-13601), none of which is a document read.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ChangeSets.{ChangeRow, OpRow}
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @sizes [10, 40]

  setup_all do
    %{world: ScalingWorlds.mission(spacecraft: 4)}
  end

  for shape <- [:update, :delete] do
    test "a preview of #{shape}s reads each transport document once", %{world: world} do
      per_op =
        for n <- @sizes do
          ids = seed(world, n)
          set_id = stage(world, unquote(shape), ids)

          {conn, rows} =
            document_rows(fn ->
              post(world.conn, world.base <> "/config/change-sets/#{set_id}/preview", %{})
            end)

          assert conn.status == 200, conn.resp_body
          discard(world)
          {n, rows / n}
        end

      for {n, rows} <- per_op do
        assert rows <= 1.0,
               "#{unquote(shape)} preview of #{n} ops read #{rows} transport documents per op: #{inspect(per_op)}"
      end
    end
  end

  test "a preview of deletes reads no profile document (QA-MS3b03)", %{world: world} do
    per_op =
      for n <- @sizes do
        ids = seed(world, n)
        set_id = stage(world, :delete, ids)

        {conn, rows} =
          document_rows(
            fn ->
              post(world.conn, world.base <> "/config/change-sets/#{set_id}/preview", %{})
            end,
            &profile_read?/1
          )

        assert conn.status == 200, conn.resp_body
        discard(world)
        {n, rows / n}
      end

    for {n, rows} <- per_op do
      assert rows == 0.0,
             "delete preview of #{n} ops read #{rows} profile documents per op: #{inspect(per_op)}"
    end
  end

  # The rows of every statement that reads transport documents, in this process.
  defp document_rows(request, read? \\ &document_read?/1) do
    me = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measure, meta, _config -> if self() == me, do: report(me, id, meta, read?) end,
      nil
    )

    conn =
      try do
        request.()
      after
        :telemetry.detach(id)
      end

    {conn, drain(id, 0)}
  end

  defp report(me, id, %{query: sql, result: {:ok, %{num_rows: rows}}}, read?) do
    if read?.(sql), do: send(me, {id, rows})
  end

  defp report(_me, _id, _meta, _read?), do: :ok

  # A profile's whole document, as `fetch_provider_profiles` reads it (the listen claims read the
  # profiles' configurations and nothing else).
  defp profile_read?(sql),
    do:
      String.contains?(sql, ~s(FROM "ground_network"."contact_provider_profiles")) and
        String.contains?(sql, ~s("metadata")) and String.starts_with?(sql, "SELECT")

  defp document_read?(sql),
    do:
      String.contains?(sql, ~s(FROM "ground_network"."comms_transports")) and
        String.contains?(sql, ~s("metadata")) and String.starts_with?(sql, "SELECT")

  defp drain(id, total) do
    receive do
      {^id, rows} -> drain(id, total + rows)
    after
      0 -> total
    end
  end

  defp seed(world, n) do
    base = Scaling.listen_port_base(n)

    for i <- 1..n do
      id = "transport-reads-#{System.unique_integer([:positive])}"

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

  defp stage(world, shape, ids) do
    conn =
      post(world.conn, world.base <> "/config/stage", %{
        "summary" => "Reads",
        "ops" => Enum.map(ids, &op(shape, &1))
      })

    assert conn.status == 201, conn.resp_body
    conn.resp_body |> Jason.decode!() |> get_in(["data", "change_set_id"])
  end

  defp op(:update, id) do
    %{
      "kind" => "transport",
      "action" => "update",
      "entity_id" => id,
      "changes" => [%{"path" => "display_name", "value" => "Renamed " <> id}]
    }
  end

  defp op(:delete, id), do: %{"kind" => "transport", "action" => "delete", "entity_id" => id}

  defp discard(world) do
    Repo.delete_all(OpRow)
    Repo.delete_all(ChangeRow)

    Repo.query!("DELETE FROM fleet.mission_config_change_sets WHERE mission_id = $1", [
      world.mission.mission_id
    ])

    Repo.query!("DELETE FROM ground_network.comms_transports WHERE mission_id = $1", [
      world.mission.mission_id
    ])

    Repo.query!("DELETE FROM ground_network.contact_provider_profiles WHERE mission_id = $1", [
      world.mission.mission_id
    ])

    :ok
  end
end
