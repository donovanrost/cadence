defmodule Cadence.MissionRuntime.Protocol.RecordArchive.AnomalyRetention do
  @moduledoc """
  Retention for `protocol_anomalies` (#1224, #694): frame and packet anomalies and the relay hand-off's
  refusals (`relay_origin_unavailable`, #1190). Nothing else deleted them, and while a relay's circuit
  to an origin is open every evidence refuses that craft's packets with one more row, so the table
  grew at the evidence rate.

  An anomaly lives `protocol_anomaly_days` (`Cadence.Platform.Retention`; the protocol archive's
  retention unless set), counted from `recorded_at`: it is evidence about a frame or packet and does
  not outlive the archive that holds it. Every kind and every mission ages the same way.

  A chunk deletes the oldest `chunk_rows` expired rows by `(recorded_at, anomaly_id)` (the
  `protocol_anomalies_recorded_at_idx` index starts the scan at the old end, across every mission),
  skipping rows another transaction holds, in the sweeper's short transaction: ingest's inserts never
  wait on it. Nothing references the rows.
  """

  @behaviour Cadence.Platform.Retention.Contracts.Rule

  alias Cadence.MissionRuntime.Retention, as: DataRetention
  alias Cadence.Platform.Repo
  alias Cadence.Platform.Retention

  @impl true
  def name, do: :protocol_anomalies

  @impl true
  def enabled?(_settings), do: true

  @impl true
  def initial_cursor, do: nil

  @impl true
  def sweep_chunk(_cursor, %DateTime{} = now, settings) do
    cutoff =
      now
      |> Retention.cutoff(DataRetention.protocol_anomaly_days(settings))
      |> DateTime.to_naive()

    limit = Keyword.fetch!(settings, :chunk_rows)

    %{num_rows: deleted} =
      Repo.query!(
        """
        WITH doomed AS (
          SELECT anomaly_id FROM mission_runtime.protocol_anomalies
          WHERE recorded_at < $1
          ORDER BY recorded_at, anomaly_id
          LIMIT $2
          FOR UPDATE SKIP LOCKED
        )
        DELETE FROM mission_runtime.protocol_anomalies a USING doomed d WHERE a.anomaly_id = d.anomaly_id
        """,
        [cutoff, limit]
      )

    {if(deleted < limit, do: :done, else: :more), deleted, nil, fn -> :ok end}
  end
end
