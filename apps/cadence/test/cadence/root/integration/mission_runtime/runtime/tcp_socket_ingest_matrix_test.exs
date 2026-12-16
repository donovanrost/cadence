# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.TCPSocketIngestMatrixTest do
  @moduledoc """
  The TCP downlink end to end, with the ingress journal on AND off (production's default is off):
  every frame lands, each with its own receipt time and its own observation identity, and none is
  dropped (DECISIONS #83, docs/apogee/plans/ingress-time-tags.md).
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Cadence.TestSupport.TCPContactFixture

  alias Cadence.MissionRuntime.Ingress.ReceiveBackpressure

  @moduletag :ingest_journal_matrix

  test "every frame lands with its own receipt time and identity, and none is dropped" do
    %{mission_id: mission_id, port: port} = start_tcp_contact!()
    test_pid = self()
    handler = "tcp-ingest-matrix-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        ReceiveBackpressure.dropped_event(),
        fn _event, measurements, _metadata, _config ->
          send(test_pid, {:dropped, measurements})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, packet: 0, active: false])
    on_exit(fn -> :gen_tcp.close(socket) end)

    # One frame at a time, each awaited to its row: a receiver that is busy (journal off: waiting
    # for the executor's capacity) reads whatever the socket holds in one `recv`, and everything in
    # one `recv` shares one receipt time. Spacing sends by a sleep let two frames coalesce under
    # load; waiting for the row guarantees the socket is empty before the next frame goes out.
    for {count, landed} <- Enum.with_index(100..107, 1) do
      assert :ok = :gen_tcp.send(socket, frame(count))
      assert length(wait_for_rows(mission_id, landed, 200)) >= landed, "no frame may be lost"
    end

    rows = wait_for_rows(mission_id, 8)
    assert length(rows) == 8, "no frame may be lost"

    times = rows |> Enum.map(& &1.receipt_time) |> Enum.sort(DateTime)
    assert length(Enum.uniq(times)) == 8, "each frame keeps its own receipt time"

    # Each frame its own identity. First-seen rule (11-17): a canonical sighting writes no
    # identity-state row, so the identities are read from the stored samples.
    identities = Enum.map(rows, & &1.provenance["storage"]["observation_identity_id"])
    assert identities |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length() == 8
    refute_received {:dropped, _measurements}
  end
end
