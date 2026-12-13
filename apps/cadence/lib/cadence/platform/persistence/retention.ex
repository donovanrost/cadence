defmodule Cadence.Platform.Persistence.Retention do
  @moduledoc """
  Retention for the tables nothing else cleans (#694): the settings every rule shares, and the
  list of rules a node sweeps.

  A rule (`Cadence.Platform.Persistence.Retention.Rule`) deletes what has aged out of one table, a chunk at
  a time; a `Retention.Sweeper` runs it on a timer. Chunking is what protects ingest: every chunk
  is its own short transaction, so no lock outlives it, and a rule never waits for a quiet moment
  (at 500 spacecraft some pass is always near).

  Settings (`config :cadence, :retention`), with the platform defaults:

    * `enabled?` (true): off for tests;
    * `chunk_rows` (2,000) and `chunk_segments` (40): the size of one chunk of a row table or of
      an archive (rows or whole segments);
    * `pause_ms` (100): between chunks; `budget_ms` (60,000): the most one sweep runs; and
      `interval_ms` (600,000): between sweeps;
    * `ingress_archive_days`, `protocol_archive_days`, `protocol_anomaly_days` and
      `watermark_event_days`: how long the
      archives keep what they index and how long the watermark history is kept; all default to the
      observation retention, so the stores can't drift apart;
    * `operational_event_runtime_days`, `operational_event_watermark_days`,
      `operational_event_settled_days` (90), `operational_event_health_days` (90),
      `operational_event_capability_days` and `operational_event_observable_days`: how long each
      class of operational event kinds is kept (`Cadence.Platform.OperationalEvents.Retention`); the others are
      kept until their owner sets days;
    * `quarantine_review_days` (7) and `quarantine_resolution_days` (30): how long a quarantined
      protocol-archive entry outlives the archive's retention for an operator to review it, and how
      long the record of a resolved item is kept
      (`Cadence.Data.Protocol.RecordArchive.Quarantine.Retention`);
    * `stream_key_margin_days` (7): added to the replay horizon below;
    * `identity_state_settlement_allowance_hours` (24) and `identity_state_interval_ms` (1 h): the
      identity-state rule (`Cadence.Data.Telemetry.Storage.ObservationIdentityStates.Retention`);
    * `background_job_days` (14): how long completed and failed background jobs remain after
      completion (`Cadence.Platform.Jobs.Retention`).

  The observation retention is `:telemetry_observation_retention`'s `retention_days` (30), the
  same setting QuestDB's day-partition retention uses.

  **The replay horizon** is the longest window a journal stream can still be replayed from: the
  longest of the ingress archive's, the protocol archive's and the journal's own retention
  (`:ingress_journal`'s `completed_stream_retention_ms`, 72 h), plus the margin. A partition
  stream key may only be deleted after it (`Cadence.Data.Runtime.PartitionStreamKeys.Retention`),
  because a replay of a stream whose key was deleted would allocate a new ordinal and give its
  effects new ids. It is computed from these same settings, never a separate number.
  """

  @defaults [
    enabled?: true,
    chunk_rows: 2_000,
    chunk_segments: 40,
    pause_ms: 100,
    budget_ms: 60_000,
    interval_ms: 600_000,
    stream_key_margin_days: 7,
    quarantine_review_days: 7,
    quarantine_resolution_days: 30,
    background_job_days: 14,
    identity_state_settlement_allowance_hours: 24,
    identity_state_interval_ms: 3_600_000
  ]

  @default_observation_days 30
  @default_journal_ms 72 * 60 * 60 * 1000
  @day_ms 86_400_000

  @doc "The settings, with the platform defaults."
  @spec settings() :: keyword()
  def settings, do: Keyword.merge(@defaults, Application.get_env(:cadence, :retention, []))

  @doc "How long the observation store keeps observations: the one retention the others follow."
  @spec observation_days() :: pos_integer()
  def observation_days do
    :cadence
    |> Application.get_env(:telemetry_observation_retention, [])
    |> Keyword.get(:retention_days, @default_observation_days)
  end

  @doc "How long the ingress archive keeps what it indexes."
  @spec ingress_archive_days(keyword()) :: pos_integer()
  def ingress_archive_days(settings \\ settings()),
    do: Keyword.get(settings, :ingress_archive_days) || observation_days()

  @doc "How long the protocol archive keeps what it indexes."
  @spec protocol_archive_days(keyword()) :: pos_integer()
  def protocol_archive_days(settings \\ settings()),
    do: Keyword.get(settings, :protocol_archive_days) || observation_days()

  @doc """
  How long a quarantined protocol-archive entry is kept: the archive's retention (past it, indexing
  the entry would only expire it again) plus the review margin.
  """
  @spec quarantine_entry_days(keyword()) :: pos_integer()
  def quarantine_entry_days(settings \\ settings()),
    do: protocol_archive_days(settings) + Keyword.fetch!(settings, :quarantine_review_days)

  @doc "How long the record of a resolved quarantine item is kept."
  @spec quarantine_resolution_days(keyword()) :: pos_integer()
  def quarantine_resolution_days(settings \\ settings()),
    do: Keyword.fetch!(settings, :quarantine_resolution_days)

  @doc "How long eligible completed and failed background jobs remain after completion."
  @spec background_job_days(keyword()) :: pos_integer()
  def background_job_days(settings \\ settings()),
    do: Keyword.fetch!(settings, :background_job_days)

  @doc """
  How long a protocol anomaly (and a relay hand-off refusal) is kept, from `recorded_at`: the protocol
  archive's retention unless `protocol_anomaly_days` is set (#1224).
  """
  @spec protocol_anomaly_days(keyword()) :: pos_integer()
  def protocol_anomaly_days(settings \\ settings()),
    do: Keyword.get(settings, :protocol_anomaly_days) || protocol_archive_days(settings)

  @doc """
  How long a class of operational events is kept (#771): the class's own setting, else what it
  follows (the observation retention; the watermark class follows `watermark_event_days`; `settled`
  is 90 days, for the settled events a newer one has superseded), raised to `floor_days` (the longest
  window a capped event read takes) when it is a default; an explicit setting is the operator's.
  """
  @spec operational_event_days(
          keyword(),
          :runtime | :watermark | :settled | :observable | :health | :capability,
          non_neg_integer()
        ) :: pos_integer()
  def operational_event_days(settings, class, floor_days \\ 0) do
    Keyword.get(settings, :"operational_event_#{class}_days") ||
      max(default_event_days(settings, class), floor_days)
  end

  defp default_event_days(settings, :watermark), do: watermark_event_days(settings)
  defp default_event_days(_settings, :settled), do: 90
  defp default_event_days(_settings, :health), do: 90
  defp default_event_days(_settings, _class), do: observation_days()

  @doc "How long the watermark event history is kept."
  @spec watermark_event_days(keyword()) :: pos_integer()
  def watermark_event_days(settings \\ settings()),
    do: Keyword.get(settings, :watermark_event_days) || observation_days()

  @doc "How long the journal keeps a settled stream, in milliseconds."
  @spec journal_retention_ms() :: pos_integer()
  def journal_retention_ms do
    :cadence
    |> Application.get_env(:ingress_journal, [])
    |> Map.new()
    |> Map.get(:completed_stream_retention_ms, @default_journal_ms)
  end

  @doc "How long the journal keeps a settled stream, in whole days (rounded up)."
  @spec journal_days() :: pos_integer()
  def journal_days, do: max(div(journal_retention_ms() + @day_ms - 1, @day_ms), 1)

  @doc "How many days a journal stream can still be replayed from, plus the margin."
  @spec replay_horizon_days(keyword()) :: pos_integer()
  def replay_horizon_days(settings \\ settings()) do
    Enum.max([
      ingress_archive_days(settings),
      protocol_archive_days(settings),
      journal_days()
    ]) + Keyword.fetch!(settings, :stream_key_margin_days)
  end

  @doc "The instant `days` before `now`."
  @spec cutoff(DateTime.t(), pos_integer()) :: DateTime.t()
  def cutoff(%DateTime{} = now, days), do: DateTime.add(now, -days * 86_400, :second)

  @doc """
  Child specs for the sweepers of the enabled `rules` (none when retention is off). The rules
  belong to their own planes, so the composition root names them (`Cadence.Application`).
  """
  @spec children([module()], keyword()) :: [Supervisor.child_spec()]
  def children(rules, settings \\ settings()) do
    if Keyword.fetch!(settings, :enabled?) do
      for rule <- rules, rule.enabled?(settings) do
        {Cadence.Platform.Persistence.Retention.Sweeper, rule: rule}
      end
    else
      []
    end
  end
end
