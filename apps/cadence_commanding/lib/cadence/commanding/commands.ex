defmodule Cadence.Commanding.Commands do
  @moduledoc """
  Mission-scoped command status projection composed from canonical request,
  queue, release-attempt, and verifier records.
  """

  alias Cadence.Commanding.Commands.QueueSource
  alias Cadence.Commanding.Queue
  alias Cadence.Commanding.Queue.Contracts.{CommandQueueEntry, CommandReleaseAttempt}
  alias Cadence.Commanding.Requests.Contracts.CommandRequest
  alias Cadence.Fleet.SourceEndpoints

  def fetch_command_request(organization_id, mission_id, command_request_id) do
    Queue.fetch_command_request(organization_id, mission_id, command_request_id)
  end

  def fetch_command_queue_entry(organization_id, mission_id, command_queue_entry_id) do
    Queue.fetch_command_queue_entry(organization_id, mission_id, command_queue_entry_id)
  end

  def fetch_command_release_attempt(organization_id, mission_id, command_release_attempt_id) do
    Queue.fetch_command_release_attempt(
      organization_id,
      mission_id,
      command_release_attempt_id
    )
  end

  def fetch_command_verifier_instance(
        organization_id,
        mission_id,
        command_verifier_instance_id
      ) do
    Queue.fetch_command_verifier_instance(
      organization_id,
      mission_id,
      command_verifier_instance_id
    )
  end

  def list_command_queue_entries(organization_id, mission_id, opts) do
    Queue.list_command_queue_entries(organization_id, mission_id, opts)
  end

  def list_command_release_attempts(organization_id, mission_id, opts) do
    Queue.list_command_release_attempts(organization_id, mission_id, opts)
  end

  def list_command_verifier_instances(organization_id, mission_id, opts) do
    Queue.list_command_verifier_instances(organization_id, mission_id, opts)
  end

  @spec snapshot(binary(), binary(), keyword()) :: map()
  def snapshot(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    observed_at = observed_at(opts)
    filters = Keyword.get(opts, :filters, %{})
    requests = records(:requests, organization_id, mission_id, opts)
    queue_entries = records(:queue_entries, organization_id, mission_id, opts)
    release_attempts = records(:release_attempts, organization_id, mission_id, opts)
    verifier_instances = records(:verifier_instances, organization_id, mission_id, opts)

    names = Keyword.get(opts, :target_names, &SourceEndpoints.display_names/3)

    target_names =
      names.(organization_id, mission_id, Enum.map(requests, & &1.source_endpoint_ref))

    all_rows =
      requests
      |> compose_rows(queue_entries, release_attempts, verifier_instances, observed_at)
      |> Enum.map(&Map.put(&1, :target_name, Map.get(target_names, &1.target)))

    %{
      mission_id: mission_id,
      observed_at: observed_at,
      freshness: :current,
      rows: all_rows |> filter_rows(filters) |> Enum.sort_by(&sort_key/1),
      targets:
        all_rows
        |> Enum.reject(&is_nil(&1.target))
        |> Enum.uniq_by(& &1.target)
        |> Enum.sort_by(& &1.target)
        |> Enum.map(&%{id: &1.target, name: &1.target_name}),
      summary: summary_from_rows(mission_id, all_rows, observed_at)
    }
  end

  @doc """
  `snapshot/3` of exactly the requests `request_ids` (their queue entries, releases and
  verifiers, in one read each); nothing is read for no ids.
  """
  @spec snapshot_of(binary(), binary(), [binary()], keyword()) :: map()
  def snapshot_of(organization_id, mission_id, request_ids, opts \\ [])
      when is_list(request_ids),
      do: snapshot(organization_id, mission_id, Keyword.put(opts, :request_ids, request_ids))

  @doc """
  The mission's command counts, in one statement (`Queue.open_command_counts/3`): `queued`,
  `release_pending` and `in_flight` for the requests in those states now, and `failed` and
  `indeterminate` for the ones whose last transition is at or after `failed_since` (default: the
  action queue's `failure_lookback_s` before `now`). An older failure is history: it is still on
  the request and in the lists, no longer in a count. The cost follows the live requests and the
  window, never the mission's history.

  Equal to `snapshot/3`'s rows classified by the same rule (`command_status/5`) and limited to
  the same window: `OpenSummaryTest` holds the two together over every state mix. The counts
  carry no rows and no times.

  Options: `now` (default the current time), `failed_since`.
  """
  @spec open_counts(binary(), binary(), keyword()) :: %{
          queued_count: non_neg_integer(),
          release_pending_count: non_neg_integer(),
          in_flight_count: non_neg_integer(),
          failed_count: non_neg_integer(),
          indeterminate_count: non_neg_integer()
        }
  def open_counts(organization_id, mission_id, opts \\ []) do
    now = Keyword.get(opts, :now) || DateTime.utc_now()

    since =
      Keyword.get_lazy(opts, :failed_since, fn ->
        DateTime.add(now, -QueueSource.failure_lookback_s())
      end)

    counts = Queue.open_command_counts(organization_id, mission_id, now, since)

    %{
      queued_count: Map.get(counts, :queued, 0),
      release_pending_count: Map.get(counts, :release_pending, 0),
      in_flight_count: Map.get(counts, :in_flight, 0),
      failed_count: Map.get(counts, :failed, 0),
      indeterminate_count: Map.get(counts, :indeterminate, 0)
    }
  end

  # A caller holds the requests it wants rows for (`requests:`, a page of groups' members, a lane's
  # open entries) and names them in `request_ids`: only those requests' queue entries, releases
  # and verifiers are read, never the mission's whole history.
  defp records(kind, organization_id, mission_id, opts) do
    case Keyword.get(opts, kind) do
      callback when is_function(callback, 3) ->
        callback.(organization_id, mission_id, [])

      _missing ->
        default_records(kind, organization_id, mission_id, Keyword.get(opts, :request_ids, []))
    end
  end

  defp default_records(_kind, _organization_id, _mission_id, []), do: []

  defp default_records(:requests, organization_id, mission_id, ids),
    do: Queue.list_command_requests(organization_id, mission_id, command_request_ids: ids)

  defp default_records(:queue_entries, organization_id, mission_id, ids),
    do: Queue.list_command_queue_entries(organization_id, mission_id, request_filter(ids))

  defp default_records(:release_attempts, organization_id, mission_id, ids),
    do: Queue.list_command_release_attempts(organization_id, mission_id, request_filter(ids))

  defp default_records(:verifier_instances, organization_id, mission_id, ids),
    do: Queue.list_command_verifier_instances(organization_id, mission_id, request_filter(ids))

  defp request_filter(ids), do: [command_request_ids: ids]

  defp observed_at(opts) do
    case Keyword.get(opts, :observed_at) do
      callback when is_function(callback, 0) -> callback.()
      _missing -> DateTime.utc_now()
    end
  end

  defp compose_rows(requests, queue_entries, release_attempts, verifier_instances, now) do
    queue_by_request = Enum.group_by(queue_entries, & &1.command_request_id)
    releases_by_request = Enum.group_by(release_attempts, & &1.command_request_id)
    verifiers_by_request = Enum.group_by(verifier_instances, & &1.command_request_id)

    Enum.map(requests, fn %CommandRequest{} = request ->
      queue_entry = queue_by_request |> Map.get(request.command_request_id, []) |> List.last()

      release_attempt =
        releases_by_request |> Map.get(request.command_request_id, []) |> List.last()

      verifiers = Map.get(verifiers_by_request, request.command_request_id, [])

      %{
        id: request.command_request_id,
        command_request_id: request.command_request_id,
        command_name: request.command_display_name || request.command_name || request.command_id,
        command_id: request.command_id,
        target: request.source_endpoint_ref,
        requested_by: requested_by_label(request.requested_by),
        requested_at: request.requested_at,
        significance: request.significance,
        request_state: request.lifecycle_state,
        verification_state: verification_state(request, release_attempt, verifiers, now),
        queue_entry: queue_entry,
        release_attempt: release_attempt,
        verifier_instances: verifiers,
        status: command_status(request, queue_entry, release_attempt, verifiers, now),
        occurred_at: latest_occurred_at(request, queue_entry, release_attempt, verifiers)
      }
    end)
  end

  defp command_status(request, queue_entry, release_attempt, verifiers, now) do
    failed_status(request, release_attempt, verifiers, now) ||
      release_transition_status(release_attempt) ||
      queue_transition_status(queue_entry) ||
      released_status(request, release_attempt, verifiers, now) ||
      queued_status(queue_entry) ||
      request.lifecycle_state ||
      :indeterminate
  end

  defp failed_status(request, release_attempt, verifiers, now) do
    if failed_verification?(request, release_attempt, verifiers, now), do: :failed
  end

  defp release_transition_status(%CommandReleaseAttempt{lifecycle_state: :release_uncertain}),
    do: :indeterminate

  defp release_transition_status(%CommandReleaseAttempt{lifecycle_state: :release_failed}),
    do: :failed

  defp release_transition_status(%CommandReleaseAttempt{lifecycle_state: :release_pending}),
    do: :release_pending

  defp release_transition_status(_release_attempt), do: nil

  defp queue_transition_status(%CommandQueueEntry{lifecycle_state: :release_pending}),
    do: :release_pending

  defp queue_transition_status(_queue_entry), do: nil

  defp released_status(
         request,
         %CommandReleaseAttempt{lifecycle_state: :released} = release_attempt,
         verifiers,
         now
       ) do
    if verification_pending?(request, release_attempt, verifiers, now),
      do: :in_flight,
      else: :released
  end

  defp released_status(_request, _release_attempt, _verifiers, _now), do: nil

  defp queued_status(%CommandQueueEntry{lifecycle_state: :pending}), do: :queued
  defp queued_status(_queue_entry), do: nil

  defp failed_verification?(request, release_attempt, verifiers, now) do
    request.verification_state in [:failed, :timed_out] or overdue?(verifiers, now) or
      match?(
        %CommandReleaseAttempt{verification_state: state} when state in [:failed, :timed_out],
        release_attempt
      ) or
      Enum.any?(verifiers, &(&1.lifecycle_state in [:failed, :timed_out]))
  end

  defp verification_pending?(request, release_attempt, verifiers, now) do
    not overdue?(verifiers, now) and
      (request.verification_state == :pending or
         match?(%CommandReleaseAttempt{verification_state: :pending}, release_attempt) or
         Enum.any?(verifiers, &(&1.lifecycle_state == :pending)))
  end

  # A verification whose window has passed is not in flight, whether or not the scheduler has
  # written the timeout yet: every pending verifier has a `timeout_at` at or before `now`, and
  # none still has time (no `timeout_at` is no window). It reads as timed out.
  defp overdue?(verifiers, now) do
    pending = Enum.filter(verifiers, &(&1.lifecycle_state == :pending))

    pending != [] and
      Enum.all?(pending, fn verifier ->
        match?(%DateTime{}, verifier.timeout_at) and
          DateTime.compare(verifier.timeout_at, now) != :gt
      end)
  end

  defp verification_state(request, release_attempt, verifiers, now) do
    verifier_states = Enum.map(verifiers, & &1.lifecycle_state)

    cond do
      :failed in verifier_states -> :failed
      overdue?(verifiers, now) -> :timed_out
      :timed_out in verifier_states -> :timed_out
      :pending in verifier_states -> :pending
      verifiers != [] and Enum.all?(verifier_states, &(&1 == :satisfied)) -> :satisfied
      match?(%CommandReleaseAttempt{}, release_attempt) -> release_attempt.verification_state
      true -> request.verification_state
    end
  end

  defp filter_rows(rows, filters) do
    Enum.filter(rows, fn row ->
      exact_matches?(row.status, filter(filters, "status", :status)) and
        exact_matches?(row.target, filter(filters, "target", :target)) and
        query_matches?(row, filter(filters, "query", :query))
    end)
  end

  defp exact_matches?(_actual, value) when value in [nil, "", "all"], do: true

  defp exact_matches?(actual, expected) when is_atom(actual),
    do: Atom.to_string(actual) == expected

  defp exact_matches?(actual, expected), do: actual == expected

  defp query_matches?(_row, value) when value in [nil, ""], do: true

  defp query_matches?(row, query) do
    query = String.downcase(query)

    Enum.any?(
      [
        row.command_name,
        row.command_id,
        row.command_request_id,
        row.target,
        row.target_name,
        row.requested_by
      ],
      fn value ->
        is_binary(value) and String.contains?(String.downcase(value), query)
      end
    )
  end

  defp summary_from_rows(mission_id, rows, observed_at) do
    counts = Enum.frequencies_by(rows, & &1.status)

    Map.merge(status_counts(rows), %{
      mission_id: mission_id,
      observed_at: observed_at,
      latest_transition_at: latest_transition_at(rows),
      freshness: :current,
      total_count: length(rows),
      released_count: Map.get(counts, :released, 0),
      rows: rows
    })
  end

  # The five counted statuses and what they say about the mission: the projection's rule, which
  # `open_counts/3` states again in SQL (`OpenRequests`).
  defp status_counts(rows) do
    counts = Enum.frequencies_by(rows, & &1.status)
    failed_count = Map.get(counts, :failed, 0)
    indeterminate_count = Map.get(counts, :indeterminate, 0)
    release_pending_count = Map.get(counts, :release_pending, 0)
    queued_count = Map.get(counts, :queued, 0)
    in_flight_count = Map.get(counts, :in_flight, 0)

    status =
      cond do
        failed_count + indeterminate_count > 0 -> :critical
        release_pending_count > 0 -> :warning
        queued_count + in_flight_count > 0 -> :info
        true -> :nominal
      end

    %{
      status: status,
      queued_count: queued_count,
      release_pending_count: release_pending_count,
      in_flight_count: in_flight_count,
      failed_count: failed_count,
      indeterminate_count: indeterminate_count,
      active_count:
        queued_count + release_pending_count + in_flight_count + failed_count +
          indeterminate_count
    }
  end

  defp latest_occurred_at(request, queue_entry, release_attempt, verifiers) do
    [
      request.requested_at,
      queue_entry && queue_entry.enqueued_at,
      release_attempt && release_attempt.attempted_at,
      release_attempt && release_attempt.released_at
      | Enum.flat_map(verifiers, &[&1.matched_at, &1.timeout_at])
    ]
    |> Enum.reject(&is_nil/1)
    |> latest_datetime()
  end

  defp latest_transition_at(rows),
    do: rows |> Enum.map(& &1.occurred_at) |> Enum.reject(&is_nil/1) |> latest_datetime()

  defp latest_datetime([]), do: nil
  defp latest_datetime(datetimes), do: Enum.max_by(datetimes, &DateTime.to_unix(&1, :microsecond))

  # #466/#470: never an email or an id as a name; a requester with no name reads "Unknown".
  defp requested_by_label(requested_by) when is_map(requested_by) do
    requested_by[:display_name] || requested_by["display_name"] || "Unknown"
  end

  defp requested_by_label(_requested_by), do: "Unknown"

  defp sort_key(row) do
    {status_rank(row.status),
     -((row.occurred_at && DateTime.to_unix(row.occurred_at, :microsecond)) || 0),
     row.command_request_id}
  end

  defp status_rank(:failed), do: 0
  defp status_rank(:indeterminate), do: 1
  defp status_rank(:release_pending), do: 2
  defp status_rank(:in_flight), do: 3
  defp status_rank(:queued), do: 4
  defp status_rank(:approval_pending), do: 5
  defp status_rank(:approved), do: 6
  defp status_rank(:validated), do: 7
  defp status_rank(:released), do: 8
  defp status_rank(_status), do: 9

  defp filter(filters, string_key, atom_key) when is_map(filters),
    do: Map.get(filters, string_key) || Map.get(filters, atom_key)
end
