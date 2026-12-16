defmodule Cadence.Telemetry.Query do
  @moduledoc """
  Backend-agnostic telemetry series query over the history and current-value stores.

  The caller resolves everything that needs dashboard or mission meaning (clock, window,
  sampling, scope, source binding, credentials) and passes plain values:

    * `run/2` takes a `Contracts.Query` and a `Contracts.Target` and returns a `Contracts.Result`
      per point: latest samples, bounded history, native decimation buckets or watermarks. It makes
      one store call per point, plus one batch read of observation identity states for latest and
      history. It halts at the first point whose store call fails.
    * `inspect_sample/2` looks one exact physical sample up through the captured history policy.
    * The point reads (current values, receipts, bounded and decimated history, raw observation
      pages, sample records and observation identity state) are the keyed reads the screens and
      the commanding briefs make over the same stores. Each is one store call; the optional first
      argument of the history and current-value reads is a store policy or an organization id, as
      the stores take it.

  Data owns no process, timeout or circuit breaker here: the caller wraps these calls in its own.
  A second time-series backend is a `Cadence.Telemetry.Storage.HistoryStore` implementation; `Query`
  and `Result` do not change.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Query.Contracts.{Query, Result, SampleQuery, Target}
  alias Cadence.Telemetry.Query.Execution
  alias Cadence.Telemetry.Storage.Contracts.PhysicalSampleQuery
  alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore, PointLatest, SampleRecords}
  alias Cadence.Telemetry.Storage.{SpacecraftReceipts, Storage}
  alias Cadence.Telemetry.Storage.Storage.ObservationIdentityStates

  @doc "Runs a series query against a resolved target."
  @spec run(Query.t(), Target.t()) :: {:ok, Result.t()} | {:error, Result.failure()}
  def run(%Query{} = query, %Target{} = target), do: Execution.run(query, target)

  @doc "Looks one exact physical sample up through the target's captured history policy."
  @spec inspect_sample(SampleQuery.t(), Target.t()) ::
          {:ok, %{organization_id: binary(), sample: Sample.t()}}
          | {:error, term()}
  def inspect_sample(%SampleQuery{} = query, %Target{} = target),
    do: Execution.inspect_sample(query, target)

  @doc "The newest value of one point."
  @spec latest_value(binary(), binary(), keyword()) :: Sample.t() | nil
  def latest_value(mission_id, point_id, opts),
    do: CurrentValueStore.latest_value(mission_id, point_id, opts)

  @doc "The newest value of one point, through a store policy or for an organization."
  @spec latest_value(term(), binary(), binary(), keyword()) :: Sample.t() | nil
  def latest_value(policy_or_organization_id, mission_id, point_id, opts),
    do: CurrentValueStore.latest_value(policy_or_organization_id, mission_id, point_id, opts)

  @doc "The newest value of every point of a mission."
  @spec latest_values_for_mission(binary(), keyword()) :: [Sample.t()]
  def latest_values_for_mission(mission_id, opts \\ []),
    do: CurrentValueStore.latest_values_for_mission(mission_id, opts)

  @doc "The newest value of every point of a mission, through a store policy or organization."
  @spec latest_values_for_mission(term(), binary(), keyword()) :: [Sample.t()]
  def latest_values_for_mission(policy_or_organization_id, mission_id, opts),
    do: CurrentValueStore.latest_values_for_mission(policy_or_organization_id, mission_id, opts)

  @doc "The newest receipt time per spacecraft over a mission's current values."
  @spec last_receipts(map(), binary()) :: %{binary() => DateTime.t()}
  def last_receipts(policy, mission_id), do: CurrentValueStore.last_receipts(policy, mission_id)

  @doc "Reads one exact physical sample through a history policy."
  @spec fetch_sample(map(), PhysicalSampleQuery.t(), keyword()) ::
          {:ok, Sample.t()} | {:error, term()}
  def fetch_sample(policy, %PhysicalSampleQuery{} = query, opts),
    do: HistoryStore.fetch_sample(policy, query, opts)

  @doc "Bounded sample history of one point."
  def sample_history(mission_id, point_id, opts),
    do: HistoryStore.sample_history(mission_id, point_id, opts)

  @doc "Bounded sample history of one point, through a history policy or for an organization."
  def sample_history(policy_or_organization_id, mission_id, point_id, opts),
    do: HistoryStore.sample_history(policy_or_organization_id, mission_id, point_id, opts)

  @doc "Bounded sample history with the store's result envelope."
  def sample_history_result(mission_id, point_id, opts),
    do: HistoryStore.sample_history_result(mission_id, point_id, opts)

  @doc "Bounded sample history with the result envelope, through a policy or organization."
  def sample_history_result(policy_or_organization_id, mission_id, point_id, opts),
    do: HistoryStore.sample_history_result(policy_or_organization_id, mission_id, point_id, opts)

  @doc "Decimated sample history of one point."
  def decimated_sample_history(mission_id, point_id, opts),
    do: HistoryStore.decimated_sample_history(mission_id, point_id, opts)

  @doc "Decimated sample history, through a history policy or for an organization."
  def decimated_sample_history(policy_or_organization_id, mission_id, point_id, opts),
    do:
      HistoryStore.decimated_sample_history(policy_or_organization_id, mission_id, point_id, opts)

  @doc "Decimated sample history with the store's result envelope."
  def decimated_sample_history_result(mission_id, point_id, opts),
    do: HistoryStore.decimated_sample_history_result(mission_id, point_id, opts)

  @doc "Decimated sample history with the result envelope, through a policy or organization."
  def decimated_sample_history_result(policy_or_organization_id, mission_id, point_id, opts),
    do:
      HistoryStore.decimated_sample_history_result(
        policy_or_organization_id,
        mission_id,
        point_id,
        opts
      )

  @doc "Watermarks of one point's history."
  def sample_watermark_result(mission_id, point_id, opts),
    do: HistoryStore.sample_watermark_result(mission_id, point_id, opts)

  @doc "Watermarks of one point's history, through a history policy or for an organization."
  def sample_watermark_result(policy_or_organization_id, mission_id, point_id, opts),
    do:
      HistoryStore.sample_watermark_result(policy_or_organization_id, mission_id, point_id, opts)

  @doc "One keyset page of raw observations of a point."
  def observation_page(organization_id, mission_id, point_id, opts),
    do: HistoryStore.observation_page(organization_id, mission_id, point_id, opts)

  @doc "Durable \"last heard\" per spacecraft from the history store."
  def receipts_by_spacecraft(organization_id, mission_id, opts \\ []),
    do: SpacecraftReceipts.latest_by_spacecraft(organization_id, mission_id, opts)

  @doc "Durable \"last heard\" per point of one spacecraft from the history store."
  def receipts_by_point(organization_id, mission_id, spacecraft_id, opts \\ []),
    do: SpacecraftReceipts.latest_by_point(organization_id, mission_id, spacecraft_id, opts)

  @doc "The newest sample of each given point of one spacecraft from the history store."
  def latest_for_points(organization_id, mission_id, spacecraft_id, point_ids, opts \\ []),
    do: PointLatest.for_spacecraft(organization_id, mission_id, spacecraft_id, point_ids, opts)

  @doc "Lists canonical sample records of a mission."
  def list_sample_records(mission_id, opts \\ []),
    do: SampleRecords.list_samples(mission_id, opts)

  @doc "Fetches one canonical sample record."
  def fetch_sample_record(organization_id, mission_id, sample_id),
    do: SampleRecords.fetch_sample(organization_id, mission_id, sample_id)

  @doc "The evidence columns of the given sample ids of a mission (one query)."
  def sample_evidence(organization_id, mission_id, sample_ids),
    do: SampleRecords.evidence_by_ids(organization_id, mission_id, sample_ids)

  @doc "Observation identity states by identity id."
  def fetch_observation_identity_states(identity_ids, opts),
    do: Storage.fetch_observation_identity_states(identity_ids, opts)

  @doc "One observation identity decision event."
  def fetch_observation_identity_decision_event(decision_event_id, opts \\ []),
    do: Storage.fetch_observation_identity_decision_event(decision_event_id, opts)

  @doc "Observation identity decision events of a mission."
  def list_observation_identity_decision_events_for_mission(mission_id, opts \\ []),
    do: Storage.list_observation_identity_decision_events_for_mission(mission_id, opts)

  @doc "Observation identity states a selection over a mission depends on."
  def list_observation_identity_states_for_selection(mission_id, opts \\ []),
    do: ObservationIdentityStates.list_for_selection(mission_id, opts)
end
