defmodule Cadence.Telemetry.Storage.HistoryStore.QuestDB do
  @moduledoc """
  QuestDB-backed telemetry history reader.

  Writes flow through `Cadence.Telemetry.Storage.Storage`; this module bridges the
  existing history read behaviour to the managed QuestDB observations table.
  """

  @behaviour Cadence.Telemetry.Storage.HistoryStore

  alias Cadence.Telemetry.Storage.Storage
  alias Cadence.Telemetry.Storage.Storage.QuestDB.ObservationPage
  alias Cadence.Telemetry.Storage.Storage.QuestDB.ObservationReader
  alias Cadence.Telemetry.Storage.Storage.QuestDB.PhysicalSampleReader

  @impl true
  def child_spec(_opts), do: nil

  @impl true
  def persist_samples(samples) when is_list(samples) do
    Storage.persist_samples(samples)
  end

  @impl true
  def persist_samples(samples, opts) when is_list(samples) and is_list(opts) do
    Storage.persist_samples(Keyword.fetch!(opts, :storage_policy), samples, [])
  end

  @impl true
  def sample_history(mission_id, point_id, opts) do
    ObservationReader.sample_history(mission_id, point_id, opts)
  end

  @impl true
  def sample_history_result(mission_id, point_id, opts) do
    ObservationReader.sample_history_result(mission_id, point_id, opts)
  end

  @impl true
  def decimated_sample_history_result(mission_id, point_id, opts) do
    ObservationReader.decimated_history_result(mission_id, point_id, opts)
  end

  @impl true
  def observation_page(mission_id, point_id, opts),
    do: ObservationPage.page(mission_id, point_id, opts)

  @impl true
  def sample_watermark_result(mission_id, point_id, opts) do
    ObservationReader.sample_watermark_result(mission_id, point_id, opts)
  end

  @impl true
  def fetch_sample(query, opts), do: PhysicalSampleReader.fetch(query, opts)

  @doc "The newest value of every (spacecraft, point) a source endpoint wrote (#831)."
  def latest_for_source_endpoint(mission_id, source_endpoint_id, opts),
    do: ObservationReader.latest_values_for_endpoint(mission_id, source_endpoint_id, opts)

  @impl true
  def reset, do: :ok
end
