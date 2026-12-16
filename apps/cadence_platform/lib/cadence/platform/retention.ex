defmodule Cadence.Platform.Retention do
  @moduledoc """
  Retention for the tables nothing else cleans (#694): the settings every rule shares, and the
  list of rules a node sweeps.

  A rule (`Cadence.Platform.Retention.Contracts.Rule`) deletes what has aged out of one table, a chunk at
  a time; a `Retention.Sweeper` runs it on a timer. Chunking is what protects ingest: every chunk
  is its own short transaction, so no lock outlives it, and a rule never waits for a quiet moment
  (at 500 spacecraft some pass is always near).

  Settings (`config :cadence_platform, :retention`), with the platform defaults:

    * `enabled?` (true): off for tests;
    * `chunk_rows` (2,000) and `chunk_segments` (40): the size of one chunk of a row table or of
      an archive (rows or whole segments);
    * `pause_ms` (100): between chunks; `budget_ms` (60,000): the most one sweep runs; and
      `interval_ms` (600,000): between sweeps;
    * `ingress_archive_days`, `protocol_archive_days`, `protocol_anomaly_days` and
      `watermark_event_days`: how long the archives keep what they index and how long the
      watermark history is kept (`Cadence.MissionRuntime.Retention` decides them; they default to the
      observation retention, so the stores can't drift apart);
    * `operational_event_runtime_days`, `operational_event_watermark_days`,
      `operational_event_settled_days` (90), `operational_event_health_days` (90),
      `operational_event_capability_days` and `operational_event_observable_days`: how long each
      class of operational event kinds is kept (`Cadence.Platform.OperationalEvents.Retention`); the others are
      kept until their owner sets days;
    * `quarantine_review_days` (7) and `quarantine_resolution_days` (30): how long a quarantined
      protocol-archive entry outlives the archive's retention for an operator to review it, and how
      long the record of a resolved item is kept
      (`Cadence.MissionRuntime.Protocol.RecordArchive.Quarantine.Retention`);
    * `stream_key_margin_days` (7): added to the replay horizon below;
    * `identity_state_settlement_allowance_hours` (24) and `identity_state_interval_ms` (1 h): the
      identity-state rule (`Cadence.Telemetry.Storage.Storage.ObservationIdentityStates.Retention`);
    * `background_job_days` (14): how long completed and failed background jobs remain after
      completion (`Cadence.Platform.Jobs.Retention`).

  **What Data decides.** The observation retention (`:telemetry_observation_retention`'s
  `retention_days`, 30, the same setting QuestDB's day-partition retention uses), the archives' and
  the journal's windows and the replay horizon are Data's settings; `Cadence.MissionRuntime.Retention`
  computes them. Platform reads none of Data's keys: the composition root passes
  `Cadence.MissionRuntime.Retention.platform_settings/0` to `children/3`, and each sweeper merges it over
  `settings/0`, so the Platform rules (`operational_event_days/3`) follow the same number the
  stores do. A caller that passes none gets the platform default (30 days).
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

  @doc "The settings, with the platform defaults."
  @spec settings() :: keyword()
  def settings,
    do: Keyword.merge(@defaults, Application.get_env(:cadence_platform, :retention, []))

  @doc "How long the record of a resolved quarantine item is kept."
  @spec quarantine_resolution_days(keyword()) :: pos_integer()
  def quarantine_resolution_days(settings \\ settings()),
    do: Keyword.fetch!(settings, :quarantine_resolution_days)

  @doc "How long eligible completed and failed background jobs remain after completion."
  @spec background_job_days(keyword()) :: pos_integer()
  def background_job_days(settings \\ settings()),
    do: Keyword.fetch!(settings, :background_job_days)

  @doc """
  How long a class of operational events is kept (#771): the class's own setting, else what it
  follows (the observation retention, `settings`' `:observation_days`; the watermark class follows
  `watermark_event_days`; `settled` is 90 days, for the settled events a newer one has superseded),
  raised to `floor_days` (the longest window a capped event read takes) when it is a default; an
  explicit setting is the operator's.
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

  defp default_event_days(settings, :watermark),
    do: Keyword.get(settings, :watermark_event_days) || observation_days(settings)

  defp default_event_days(_settings, :settled), do: 90
  defp default_event_days(_settings, :health), do: 90
  defp default_event_days(settings, _class), do: observation_days(settings)

  defp observation_days(settings),
    do: Keyword.get(settings, :observation_days, @default_observation_days)

  @doc "The instant `days` before `now`."
  @spec cutoff(DateTime.t(), pos_integer()) :: DateTime.t()
  def cutoff(%DateTime{} = now, days), do: DateTime.add(now, -days * 86_400, :second)

  @doc """
  Child specs for the sweepers of the enabled `rules` (none when retention is off). The rules
  belong to their own planes, so the composition root names them (`Cadence.Application`).

  `passed` is what other layers decide and Platform must not read for itself (the observation
  retention, `Cadence.MissionRuntime.Retention.platform_settings/0`): it is merged over `settings` for
  `enabled?/1` and handed to each sweeper, which merges it over `settings/0` for every sweep.
  """
  @spec children([module()], keyword(), keyword()) :: [Supervisor.child_spec()]
  def children(rules, settings \\ settings(), passed \\ []) do
    settings = Keyword.merge(settings, passed)

    if Keyword.fetch!(settings, :enabled?) do
      for rule <- rules, rule.enabled?(settings) do
        {Cadence.Platform.Retention.Sweeper, sweeper_opts(rule, passed)}
      end
    else
      []
    end
  end

  defp sweeper_opts(rule, []), do: [rule: rule]
  defp sweeper_opts(rule, passed), do: [rule: rule, passed: passed]
end
