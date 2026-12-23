defmodule Aged.ObservationStage do
  @moduledoc """
  Turns sample specs into the product's own `Sample` and `ObservationEnvelope` (so ids, identity
  digests and provenance columns are the product's) and persists them to QuestDB through the
  product's `ObservationWriter` (ILP over HTTP).
  """

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Storage.Storage.{ObservationEnvelope, WriteContext}
  alias Cadence.Telemetry.Storage.Storage.QuestDB.ObservationWriter

  @batch 4_000

  def write_day(ctx, specs) do
    contexts =
      Map.new(0..(length(ctx.spacecraft) - 1), fn i ->
        craft = Enum.at(ctx.spacecraft, i)

        {:ok, context} =
          WriteContext.new(
            organization_id: ctx.organization_id,
            mission_id: ctx.mission_id,
            realm: :flight,
            data_source_id: ctx.data_source_id,
            binding_id: ctx.binding_id,
            source_endpoint_id: craft["endpoint"],
            recorded_at: ~U[2026-01-01 00:00:00.000000Z],
            metadata: %{}
          )

        {i, context}
      end)

    specs
    |> Enum.chunk_every(@batch)
    |> Enum.map(fn chunk ->
      envelopes = Enum.map(chunk, &envelope(ctx, contexts, &1))

      case ObservationWriter.persist_envelopes(envelopes, timeout: 120_000) do
        :ok -> length(envelopes)
        {:error, reason} -> raise "QuestDB write failed: #{inspect(reason)}"
      end
    end)
    |> Enum.sum()
  end

  defp envelope(ctx, contexts, spec) do
    craft = Enum.at(ctx.spacecraft, spec.craft)
    point = spec.point
    generation = DateTime.from_naive!(spec.at, "Etc/UTC")
    receipt = DateTime.add(generation, spec.receipt_delay_ms, :millisecond)
    packet = ctx.packets[point["packet"]] || %{}

    sample = %Sample{
      sample_id: spec.sample_id,
      mission_id: ctx.mission_id,
      spacecraft_id: craft["id"],
      point_id: point["id"],
      point_name: point["id"],
      semantic_id: point["parameter_id"],
      qualified_name: "/parameters/#{point["packet"]}/#{point["name"]}",
      mission_model_revision_id: ctx.mission_model_revision_id,
      runtime_plan_id: ctx.runtime_plan_id,
      packet_definition_id: point["packet_definition_id"] || packet["id"],
      packet_definition_version: point["version"] || 1,
      packet_id: "aged-packet:" <> spec.pass_key,
      evidence_id: "aged-evidence:" <> spec.sample_id,
      raw_value: spec.value,
      engineering_value: spec.value,
      quality_state: :good,
      generation_time: generation,
      receipt_time: receipt,
      provenance: %{}
    }

    {:ok, envelope} =
      ObservationEnvelope.from_sample(Map.fetch!(contexts, spec.craft), sample, [])

    %{envelope | ingested_at: DateTime.add(receipt, 300, :millisecond)}
  end
end
