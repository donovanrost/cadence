defmodule Cadence.Commanding.Commands.OpenCountsTest do
  @moduledoc """
  `Commands.open_counts/3` (R144, QA-14102): the counts come from the live requests and the failure
  window only, and equal the whole-history projection's rows classified by the same rule and
  limited to the same window. A failure older than the window is not counted; a verification
  whose window has passed is not in flight.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Commanding.Commands
  alias Cadence.Commanding.Commands.QueueSource
  alias Cadence.Commanding.Queue
  alias Cadence.Commanding.Queue.CommandVerifierInstance
  alias Cadence.Commanding.Queue.Contracts.{CommandQueueEntry, CommandReleaseAttempt}

  alias Cadence.Commanding.Queue.{
    CommandQueueEntryRow,
    CommandReleaseAttemptRow,
    CommandVerifierInstanceRow
  }

  alias Cadence.CommandReviewFixtures, as: Fixtures
  alias Cadence.Platform.Repo

  @now ~U[2026-12-01 12:00:00.000000Z]

  setup do
    {:ok, c: Fixtures.scope!()}
  end

  defp request!(c, lifecycle, verification \\ nil, requested_at \\ @now) do
    Fixtures.request!(c, %{
      lifecycle_state: lifecycle,
      verification_state: verification,
      requested_at: requested_at
    })
  end

  defp entry!(c, request, state, enqueued_at \\ @now) do
    %{
      command_request_id: request.command_request_id,
      organization_id: c.org,
      mission_id: c.mission,
      source_endpoint_ref: request.source_endpoint_ref,
      queue_lane_key: request.source_endpoint_ref,
      queue_sequence: System.unique_integer([:positive]),
      lifecycle_state: state,
      enqueued_at: enqueued_at
    }
    |> CommandQueueEntry.new()
    |> CommandQueueEntryRow.changeset()
    |> Repo.insert!()
  end

  defp attempt!(c, request, entry, state, opts \\ []) do
    %{
      organization_id: c.org,
      mission_id: c.mission,
      command_queue_entry_id: entry.command_queue_entry_id,
      command_request_id: request.command_request_id,
      source_endpoint_ref: request.source_endpoint_ref,
      realized_contact_id: "contact-1",
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      lifecycle_state: state,
      verification_state: opts[:verification],
      released_by: %{},
      attempted_at: Keyword.get(opts, :at, @now),
      released_at: if(state == :released, do: Keyword.get(opts, :at, @now))
    }
    |> CommandReleaseAttempt.new()
    |> CommandReleaseAttemptRow.changeset()
    |> Repo.insert!()
  end

  defp verifier!(c, request, attempt, state, matched_at \\ nil) do
    %{
      organization_id: c.org,
      mission_id: c.mission,
      command_request_id: request.command_request_id,
      command_release_attempt_id: attempt.command_release_attempt_id,
      source_endpoint_ref: request.source_endpoint_ref,
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      verifier_id: "v1",
      verifier_name: "Verifier",
      lifecycle_state: state,
      matched_at: matched_at
    }
    |> CommandVerifierInstance.new()
    |> CommandVerifierInstanceRow.changeset()
    |> Repo.insert!()
  end

  @window 86_400
  @since DateTime.add(@now, -@window)

  # The projection of every request the mission has, counted by the rule the SQL states: a
  # failed or uncertain request only inside the window.
  defp expected(org, mission, now \\ @now, since \\ @since) do
    ids = org |> Queue.list_command_requests(mission) |> Enum.map(& &1.command_request_id)

    rows =
      org
      |> Commands.snapshot_of(mission, ids, observed_at: fn -> now end)
      |> Map.fetch!(:rows)

    counted =
      Enum.filter(rows, fn row ->
        row.status in [:queued, :release_pending, :in_flight] or
          (row.status in [:failed, :indeterminate] and
             DateTime.compare(row.occurred_at, since) != :lt)
      end)

    counts = Enum.frequencies_by(counted, & &1.status)

    %{
      queued_count: Map.get(counts, :queued, 0),
      release_pending_count: Map.get(counts, :release_pending, 0),
      in_flight_count: Map.get(counts, :in_flight, 0),
      failed_count: Map.get(counts, :failed, 0),
      indeterminate_count: Map.get(counts, :indeterminate, 0)
    }
  end

  defp counts(c, now \\ @now), do: Commands.open_counts(c.org, c.mission, now: now)

  # Each counted status, and requests that never count again.
  defp seed!(c) do
    queued = request!(c, :queued)
    entry!(c, queued, :pending)

    releasing = request!(c, :queued)
    entry!(c, releasing, :release_pending)

    in_flight = request!(c, :released, :pending)
    attempt!(c, in_flight, entry!(c, in_flight, :released), :released, verification: :pending)

    failed = request!(c, :released, :failed)
    attempt!(c, failed, entry!(c, failed, :released), :released, verification: :failed)

    uncertain = request!(c, :queued)
    attempt!(c, uncertain, entry!(c, uncertain, :release_pending), :release_uncertain)

    verified = request!(c, :released, :satisfied)

    released =
      attempt!(c, verified, entry!(c, verified, :released), :released, verification: :satisfied)

    verifier!(c, verified, released, :satisfied)

    unverified = request!(c, :released, :not_required)

    attempt!(c, unverified, entry!(c, unverified, :released), :released,
      verification: :not_required
    )

    canceled = request!(c, :canceled)
    entry!(c, canceled, :canceled)
    request!(c, :approval_pending)
    request!(c, :rejected)

    %{
      open: [queued, releasing, in_flight, failed, uncertain],
      settled: [verified, unverified, canceled]
    }
  end

  test "each open state is counted once and settled requests are not", %{c: c} do
    seed!(c)

    summary = counts(c)

    assert summary.queued_count == 1
    assert summary.release_pending_count == 1
    assert summary.in_flight_count == 1
    assert summary.failed_count == 1
    assert summary.indeterminate_count == 1
  end

  test "the counts equal the whole-history projection's", %{c: c} do
    seed!(c)

    assert counts(c) == expected(c.org, c.mission)
  end

  test "a request that settles drops out of the counts", %{c: c} do
    request = request!(c, :released, :pending)

    attempt =
      attempt!(c, request, entry!(c, request, :released), :released, verification: :pending)

    verifier = verifier!(c, request, attempt, :pending)

    assert counts(c).in_flight_count == 1

    Repo.update!(Ecto.Changeset.change(verifier, lifecycle_state: "satisfied"))

    Repo.update!(Ecto.Changeset.change(attempt, verification_state: "satisfied"))

    Queue.CommandRequestRow
    |> Repo.get!(request.command_request_id)
    |> Ecto.Changeset.change(verification_state: "satisfied")
    |> Repo.update!()

    assert counts(c).in_flight_count == 0
  end

  test "another mission's requests are not counted", %{c: c} do
    seed!(c)
    other = Fixtures.scope!()
    request = request!(other, :queued)
    entry!(other, request, :pending)

    assert counts(c).queued_count == 1
  end

  describe "failed_command_request_ids" do
    test "names the failures with a transition inside the window only", %{c: c} do
      since = DateTime.add(@now, -86_400)
      old = DateTime.add(@now, -90_000)

      recent_failure = request!(c, :released, :failed, old)

      attempt!(c, recent_failure, entry!(c, recent_failure, :released, old), :release_failed,
        at: @now
      )

      old_failure = request!(c, :released, :failed, old)
      attempt!(c, old_failure, entry!(c, old_failure, :released, old), :release_failed, at: old)

      verifier_failure = request!(c, :released, :pending, old)

      attempt =
        attempt!(c, verifier_failure, entry!(c, verifier_failure, :released, old), :released,
          at: old
        )

      verifier!(c, verifier_failure, attempt, :timed_out, @now)

      queued_recent = request!(c, :queued)
      entry!(c, queued_recent, :pending)

      ids = Queue.failed_command_request_ids(c.org, c.mission, since)

      assert Enum.sort(ids) ==
               Enum.sort([recent_failure.command_request_id, verifier_failure.command_request_id])
    end
  end

  describe "QueueSource.issues/1" do
    test "reads only the failures inside the lookback, from the open set", %{c: c} do
      old = DateTime.add(@now, -90_000)

      recent = request!(c, :released, :failed, old)

      attempt!(c, recent, entry!(c, recent, :released, old), :release_failed,
        at: DateTime.add(@now, -60)
      )

      stale = request!(c, :released, :failed, old)
      attempt!(c, stale, entry!(c, stale, :released, old), :release_failed, at: old)

      settled = request!(c, :released, :satisfied, @now)
      attempt!(c, settled, entry!(c, settled, :released), :released, verification: :satisfied)

      query = Query.new(c.scope, c.mission, @now)

      assert [%{kind: :command_failed, count: 1, fields: %{command_requests: [ref]}}] =
               QueueSource.issues(query)

      assert ref.id == recent.command_request_id
    end
  end

  describe "the failure window" do
    test "a failure inside the window counts, the same failure aged past it does not", %{c: c} do
      recent = request!(c, :released, :failed, DateTime.add(@now, -90_000))

      attempt!(c, recent, entry!(c, recent, :released, DateTime.add(@now, -90_000)), :released,
        verification: :failed,
        at: DateTime.add(@now, -60)
      )

      old = request!(c, :released, :failed, DateTime.add(@now, -200_000))

      attempt!(c, old, entry!(c, old, :released, DateTime.add(@now, -200_000)), :released,
        verification: :failed,
        at: DateTime.add(@now, -190_000)
      )

      assert %{failed_count: 1} = counts(c)
      assert counts(c) == expected(c.org, c.mission)

      later = DateTime.add(@now, 2 * @window)
      assert %{failed_count: 0} = counts(c, later)
      assert counts(c, later) == expected(c.org, c.mission, later, DateTime.add(later, -@window))
    end

    test "an uncertain release counts as indeterminate inside the window only", %{c: c} do
      request = request!(c, :queued)
      attempt!(c, request, entry!(c, request, :release_pending), :release_uncertain)

      assert %{indeterminate_count: 1, release_pending_count: 0} = counts(c)
      assert %{indeterminate_count: 0} = counts(c, DateTime.add(@now, 2 * @window))
    end

    test "the lookback is the action queue's", %{c: c} do
      request = request!(c, :released, :failed)
      attempt!(c, request, entry!(c, request, :released), :released, verification: :failed)

      assert %{failed_count: 1} = Commands.open_counts(c.org, c.mission, now: @now)

      assert %{failed_count: 0} =
               Commands.open_counts(c.org, c.mission,
                 now: DateTime.add(@now, QueueSource.failure_lookback_s() + 60)
               )
    end
  end

  describe "a verification whose window has passed" do
    test "is not in flight: it reads as timed out until the scheduler writes it", %{c: c} do
      request = request!(c, :released, :pending)

      attempt =
        attempt!(c, request, entry!(c, request, :released), :released, verification: :pending)

      verifier = verifier!(c, request, attempt, :pending)

      assert %{in_flight_count: 1, failed_count: 0} = counts(c)

      verifier
      |> Ecto.Changeset.change(timeout_at: DateTime.add(@now, 60))
      |> Repo.update!()

      assert %{in_flight_count: 1, failed_count: 0} = counts(c)
      assert %{in_flight_count: 0, failed_count: 1} = counts(c, DateTime.add(@now, 120))

      assert counts(c, DateTime.add(@now, 120)) ==
               expected(
                 c.org,
                 c.mission,
                 DateTime.add(@now, 120),
                 DateTime.add(@now, 120 - @window)
               )
    end

    test "stays in flight while any pending verifier still has time", %{c: c} do
      request = request!(c, :released, :pending)

      attempt =
        attempt!(c, request, entry!(c, request, :released), :released, verification: :pending)

      expired = verifier!(c, request, attempt, :pending)
      open = verifier!(c, request, attempt, :pending)

      expired
      |> Ecto.Changeset.change(timeout_at: DateTime.add(@now, -60))
      |> Repo.update!()

      open
      |> Ecto.Changeset.change(timeout_at: DateTime.add(@now, 600))
      |> Repo.update!()

      assert %{in_flight_count: 1, failed_count: 0} = counts(c)
    end
  end

  test "a failed release followed by a released one is its latest: not a failure", %{c: c} do
    request = request!(c, :released, :satisfied)
    entry = entry!(c, request, :released)
    attempt!(c, request, entry, :release_failed, at: DateTime.add(@now, -120))
    released = attempt!(c, request, entry, :released, verification: :satisfied)
    verifier!(c, request, released, :satisfied)

    assert counts(c) == expected(c.org, c.mission)
    assert %{failed_count: 0, in_flight_count: 0} = counts(c)
  end

  # R62: the counts read the latest entry, the latest release and the open verifier states of each
  # open request. Held to the whole-history projection over the product of every state a request,
  # its entry, its release and its verifiers can be in, with and without older history behind them.
  describe "parity with the projection over every state mix" do
    @request_states [:queued, :released]
    @request_verifications [nil, :pending, :failed, :satisfied]
    @entry_states [nil, :pending, :release_pending, :released, :canceled]
    @plain_attempts [nil, :release_pending, :release_failed, :release_uncertain]
    @released_verifications [nil, :pending, :failed, :satisfied]
    @verifier_sets [[], [:satisfied], [:pending], [:timed_out], [:satisfied, :failed]]
    @older_attempts [:release_failed, :release_uncertain, :released]

    defp attempt_cases do
      @plain_attempts ++
        for v <- @released_verifications, set <- @verifier_sets, do: {:released, v, set}
    end

    defp build_attempt!(c, request, entry, {:released, verification, verifiers}, at) do
      attempt = attempt!(c, request, entry, :released, verification: verification, at: at)
      for state <- verifiers, do: verifier!(c, request, attempt, state)
      attempt
    end

    defp build_attempt!(c, request, entry, state, at),
      do: attempt!(c, request, entry, state, at: at)

    # A request has one queue entry (a unique index) and any number of release attempts.
    defp mix!(c, lifecycle, verification, entry_state, attempt_case, older) do
      request = request!(c, lifecycle, verification)
      older_at = DateTime.add(@now, -3_600)
      entry = entry_state && entry!(c, request, entry_state)

      if older,
        do: build_attempt!(c, request, entry || entry!(c, request, :released), older, older_at)

      if attempt_case,
        do: build_attempt!(c, request, entry || entry!(c, request, :released), attempt_case, @now)
    end

    @tag timeout: 120_000
    test "counts equal the projection's for every mix and history", %{c: c} do
      for lifecycle <- @request_states,
          verification <- @request_verifications,
          entry_state <- @entry_states,
          attempt_case <- attempt_cases() do
        mix!(c, lifecycle, verification, entry_state, attempt_case, nil)
      end

      for entry_state <- [:pending, :released],
          verification <- [nil, :pending],
          attempt_case <- attempt_cases(),
          older <- @older_attempts do
        mix!(c, :released, verification, entry_state, attempt_case, older)
      end

      open = counts(c)

      assert open == expected(c.org, c.mission)

      for {key, count} <- open, do: assert(count > 0, "#{key} is not covered by the mix")
    end
  end
end
