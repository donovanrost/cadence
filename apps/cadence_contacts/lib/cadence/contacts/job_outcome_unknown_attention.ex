defmodule Cadence.Contacts.JobOutcomeUnknownAttention do
  @moduledoc """
  The `job_outcome_unknown` source of the mission attention read (ux U54): Cadence stopped while
  a job that isn't safe to run again was running, so nobody knows whether it finished. Cadence
  won't run it again by itself; an operator checks, then retries it or closes the item.

  One item per run (`job_outcome_unknown:<job_id>:<attempt>`; Jobs.OutcomeResolutions). P2,
  P1 when the job's pass starts within 2 h or is live (the default rule over `starts_at`). Retry
  and close are operator actions, audited in the item's resolution (actor, time, note).
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.Action
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Contacts.Bookings
  alias Cadence.Contacts.Bookings.ScheduleOperation
  alias Cadence.Contacts.JobOutcomeWords
  alias Cadence.GroundNetwork.ProviderSetup
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.Contracts.Job
  alias Cadence.Platform.Repo

  @source "job_outcome_unknown"
  @conflict "outcome_unknown"

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :retry, input: :confirmation},
      %Action{name: :resolve, input: :reason}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def outcome(:resolve, %Query{} = query, _before, %{job: job, row: row}),
    do: {:ok, present(query, job, row)}

  # The job goes back in the queue: the run is accepted, not finished.
  def outcome(:retry, %Query{} = query, _before, %{job: job, row: row}) do
    issue = present(query, job, row)
    {:accepted, issue, %{run: %{job_id: issue.fields.item.job.id, status: "queued"}}}
  end

  defp present(query, job, row) do
    item = decided_item(query.organization_id, query.mission_id, job, row)
    AttentionIssue.present(__MODULE__, item, query)
  end

  @impl true
  def pass_attached?, do: true

  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    case Jobs.outcome_unknown_jobs(mission) do
      [] ->
        []

      jobs ->
        providers = providers(org, mission)
        Enum.map(jobs, &item(&1, org, mission, providers))
    end
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(_org, mission),
    do: %{open: length(Jobs.outcome_unknown_jobs(mission)), acknowledged: 0}

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(_org, mission, %DateTime{} = since) do
    for row <- Jobs.outcome_resolutions_since(mission, since) do
      %{
        id: row.item_id,
        source: @source,
        conflict: @conflict,
        resolved_by: row.actor,
        action: row.action,
        resolved_at: row.resolved_at,
        note: row.note
      }
    end
  end

  @doc """
  The resolved item of a job an operator decided (retried or closed): the console wrote the
  decision through `Jobs.decide_outcome_unknown/4`; `row` is what it returned.
  """
  @spec decided_item(binary(), binary(), Job.t(), map()) :: map()
  def decided_item(org, mission, %Job{} = job, row) do
    item = item(job, org, mission, providers(org, mission))

    %{
      item
      | state: "resolved",
        actions: [],
        resolution: %{
          action: row.action,
          actor: row.actor,
          at: row.resolved_at,
          note: row.note,
          provider_reference: nil
        }
    }
  end

  defp item(%Job{} = job, org, mission, providers) do
    {context, reservation} = context(job, org, mission, providers)

    %{
      id: Jobs.outcome_unknown_item_id(job),
      source: @source,
      conflict: @conflict,
      state: "open",
      raised_at: job.completed_at,
      acknowledged_by: nil,
      resolution: nil,
      job: %{
        id: job.job_id,
        type_key: Atom.to_string(job.job_type),
        run_id: job.run_id,
        attempt: job.attempt_count,
        node: nil
      },
      words: JobOutcomeWords.words(job.job_type, context),
      started_at: job.started_at,
      found_at: job.completed_at,
      actions: ["retry", "close"]
    }
    |> Map.merge(pass(reservation))
  end

  # What the words and the pass fields come from: a booking's operation and its reservation;
  # a TSDB run's payload. Anything missing just falls back to the type's noun.
  defp context(%Job{job_type: :contact_schedule_operation} = job, org, mission, providers) do
    case schedule_operation(job.run_id) do
      %ScheduleOperation{} = operation ->
        reservation = reservation(org, mission, operation.reservation_id)

        provider_id =
          (reservation && reservation.provider_id) ||
            get_in(operation.input || %{}, ["provider_id"])

        {%{action: operation.action, provider_name: get_in(providers, [provider_id])},
         reservation}

      nil ->
        {%{}, nil}
    end
  end

  defp context(%Job{payload: payload}, _org, _mission, _providers) when is_map(payload) do
    {%{
       operation: text(payload["operation"]),
       source_name: text(payload["display_name"] || payload["data_source_name"]),
       artifact_name: text(payload["artifact_name"]),
       definition_name: text(payload["definition_name"]),
       definition_count: payload["definition_count"],
       span_from: text(payload["span_from"]),
       span_to: text(payload["span_to"])
     }, nil}
  end

  defp context(_job, _org, _mission, _providers), do: {%{}, nil}

  defp schedule_operation(run_id) when is_binary(run_id) do
    case Ecto.UUID.cast(run_id) do
      {:ok, id} -> Repo.get(ScheduleOperation, id)
      :error -> nil
    end
  end

  defp schedule_operation(_run_id), do: nil

  defp reservation(org, mission, id) when is_binary(id) do
    case Bookings.fetch_provider_reservation(org, mission, id) do
      {:ok, reservation} -> reservation
      _missing -> nil
    end
  end

  defp reservation(_org, _mission, _id), do: nil

  defp pass(nil) do
    %{
      realized_contact_id: nil,
      contact_id: nil,
      spacecraft_id: nil,
      provider_reservation_id: nil,
      ground_station_ref: nil,
      provider_id: nil,
      starts_at: nil,
      ends_at: nil
    }
  end

  defp pass(reservation) do
    %{
      realized_contact_id: nil,
      contact_id: reservation.scheduled_contact_id,
      spacecraft_id: reservation.spacecraft_id,
      provider_reservation_id: reservation.provider_reservation_id,
      ground_station_ref:
        Enum.find_value(
          [reservation.provider_confirmed_snapshot_document, reservation.request_document],
          &(is_map(&1) && &1["ground_station_ref"])
        ),
      provider_id: reservation.provider_id,
      starts_at: reservation.starts_at,
      ends_at: reservation.ends_at
    }
  end

  defp providers(org, mission) do
    org
    |> ProviderSetup.list_providers(mission)
    |> Map.new(&{&1.provider_id, &1.display_name})
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil
end
