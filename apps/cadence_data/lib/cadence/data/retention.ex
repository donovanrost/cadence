defmodule Cadence.Data.Retention do
  @moduledoc """
  Data's retention decisions: how long the stores keep what they hold, and how far back a journal
  stream can still be replayed from.

  The settings come from `Cadence.Platform.Retention.settings/0` (`config :cadence_platform, :retention`)
  and from Data's own keys: `:telemetry_observation_retention`'s `retention_days` (30, the same
  setting QuestDB's day-partition retention uses) and `:ingress_journal`'s
  `completed_stream_retention_ms` (72 h). The archives' windows default to the observation
  retention, so the stores can't drift apart.

  **The replay horizon** is the longest window a journal stream can still be replayed from: the
  longest of the ingress archive's, the protocol archive's and the journal's own retention, plus
  the margin (`stream_key_margin_days`). A partition stream key may only be deleted after it
  (`Cadence.Data.Runtime.PartitionStreamKeys.Retention`), because a replay of a stream whose key
  was deleted would allocate a new ordinal and give its effects new ids. It is computed from these
  same settings, never a separate number.

  Platform's rules follow the observation retention too; `platform_settings/0` is what the
  composition root passes them (`Cadence.Platform.Retention.children/3`).
  """

  alias Cadence.Platform.Retention

  @default_observation_days 30
  @default_journal_ms 72 * 60 * 60 * 1000
  @day_ms 86_400_000

  @doc "How long the observation store keeps observations: the one retention the others follow."
  @spec observation_days() :: pos_integer()
  def observation_days do
    :cadence_data
    |> Application.get_env(:telemetry_observation_retention, [])
    |> Keyword.get(:retention_days, @default_observation_days)
  end

  @doc "The settings Data decides that Platform's rules follow, to pass to `Retention.children/3`."
  @spec platform_settings() :: keyword()
  def platform_settings, do: [observation_days: observation_days()]

  @doc "How long the ingress archive keeps what it indexes."
  @spec ingress_archive_days(keyword()) :: pos_integer()
  def ingress_archive_days(settings \\ Retention.settings()),
    do: Keyword.get(settings, :ingress_archive_days) || observation_days()

  @doc "How long the protocol archive keeps what it indexes."
  @spec protocol_archive_days(keyword()) :: pos_integer()
  def protocol_archive_days(settings \\ Retention.settings()),
    do: Keyword.get(settings, :protocol_archive_days) || observation_days()

  @doc """
  How long a quarantined protocol-archive entry is kept: the archive's retention (past it, indexing
  the entry would only expire it again) plus the review margin.
  """
  @spec quarantine_entry_days(keyword()) :: pos_integer()
  def quarantine_entry_days(settings \\ Retention.settings()),
    do: protocol_archive_days(settings) + Keyword.fetch!(settings, :quarantine_review_days)

  @doc """
  How long a protocol anomaly (and a relay hand-off refusal) is kept, from `recorded_at`: the protocol
  archive's retention unless `protocol_anomaly_days` is set (#1224).
  """
  @spec protocol_anomaly_days(keyword()) :: pos_integer()
  def protocol_anomaly_days(settings \\ Retention.settings()),
    do: Keyword.get(settings, :protocol_anomaly_days) || protocol_archive_days(settings)

  @doc "How long the watermark event history is kept."
  @spec watermark_event_days(keyword()) :: pos_integer()
  def watermark_event_days(settings \\ Retention.settings()),
    do: Keyword.get(settings, :watermark_event_days) || observation_days()

  @doc "How long the journal keeps a settled stream, in milliseconds."
  @spec journal_retention_ms() :: pos_integer()
  def journal_retention_ms do
    :cadence_data
    |> Application.get_env(:ingress_journal, [])
    |> Map.new()
    |> Map.get(:completed_stream_retention_ms, @default_journal_ms)
  end

  @doc "How long the journal keeps a settled stream, in whole days (rounded up)."
  @spec journal_days() :: pos_integer()
  def journal_days, do: max(div(journal_retention_ms() + @day_ms - 1, @day_ms), 1)

  @doc "How many days a journal stream can still be replayed from, plus the margin."
  @spec replay_horizon_days(keyword()) :: pos_integer()
  def replay_horizon_days(settings \\ Retention.settings()) do
    Enum.max([
      ingress_archive_days(settings),
      protocol_archive_days(settings),
      journal_days()
    ]) + Keyword.fetch!(settings, :stream_key_margin_days)
  end
end
