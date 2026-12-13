defmodule Cadence.Platform.JobsClaimPriorityTest do
  @moduledoc """
  #1272: a booking's job waited behind bulk pass-prediction jobs in the FIFO claim (#1266's hosted
  500-craft run). Interactive jobs are claimed ahead of bulk, one slot is theirs alone, and bulk
  still progresses under a steady stream of bookings.
  """
  use Cadence.RuntimeCase, async: false

  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.BackgroundJobRow
  alias Cadence.Platform.Jobs.Contracts.Job
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Platform.Repo

  @mission "mission-claim-priority"

  test "the priority comes from the job type, written on insert" do
    assert Job.priority(:contact_schedule_operation) == 0
    assert Job.priority(:pass_prediction) == 1
    assert Job.priority(:ephemeris_upload) == 1

    {:ok, booking} = enqueue(:contact_schedule_operation, "booking")
    {:ok, bulk} = enqueue(:pass_prediction, "bulk")

    assert %{priority: 0} = Repo.get!(BackgroundJobRow, booking.job_id)
    assert %{priority: 1} = Repo.get!(BackgroundJobRow, bulk.job_id)
  end

  test "with every shared slot held by bulk and 500 bulk queued, a booking takes the interactive slot" do
    bulk_backlog(504)
    assert %{shared: running, interactive: []} = Jobs.claim_slots(4, 1)
    assert length(running) == 4 and Enum.all?(running, &(&1.job_type == :pass_prediction))

    {:ok, booking} = enqueue(:contact_schedule_operation, "booking-late")

    # The dispatcher's next cycle: no shared slot is free, the interactive one is.
    assert %{shared: [], interactive: [claimed]} = Jobs.claim_slots(0, 1)
    assert claimed.job_id == booking.job_id
  end

  test "the interactive slot never takes bulk work" do
    bulk_backlog(3)
    assert %{shared: [], interactive: []} = Jobs.claim_slots(0, 1)
  end

  test "the shared slots take a booking ahead of older bulk while bulk runs" do
    bulk_backlog(3)
    assert %{shared: [%{job_type: :pass_prediction}]} = Jobs.claim_slots(1, 0)
    {:ok, booking} = enqueue(:contact_schedule_operation, "booking-shared")

    assert [claimed] = Jobs.claim_jobs(1)
    assert claimed.job_id == booking.job_id
  end

  test "bulk work still runs under a steady stream of bookings" do
    bulk_backlog(2)

    for n <- 1..3, do: {:ok, _} = enqueue(:contact_schedule_operation, "stream-#{n}")

    # No bulk job is running, so one shared slot goes to the oldest bulk job.
    assert %{shared: [first]} = Jobs.claim_slots(1, 0)
    assert first.job_type == :pass_prediction

    # With that one running, bookings come first again.
    assert %{shared: [second]} = Jobs.claim_slots(1, 0)
    assert second.job_type == :contact_schedule_operation

    {:ok, _completed} = Jobs.record_execution_result(first, {:ok, :done})
    assert %{shared: [third]} = Jobs.claim_slots(1, 0)
    assert third.job_type == :pass_prediction
  end

  test "concurrent claims never return the same job twice" do
    bulk_backlog(40)
    for n <- 1..10, do: {:ok, _} = enqueue(:contact_schedule_operation, "concurrent-#{n}")

    claimed =
      1..8
      |> Task.async_stream(fn _n -> Jobs.claim_slots(4, 1) end, max_concurrency: 8)
      |> Enum.flat_map(fn {:ok, %{shared: shared, interactive: interactive}} ->
        shared ++ interactive
      end)

    # SKIP LOCKED may hand a contended claimer fewer rows; it never hands two the same one.
    rest = drain([])
    ids = Enum.map(claimed ++ rest, & &1.job_id)
    assert length(ids) == length(Enum.uniq(ids))
    assert length(ids) == 50
  end

  test "the dispatcher runs a booking while every shared slot holds bulk work" do
    owner = self()
    gate = make_ref()

    start_job_runtime(%{
      pass_prediction: fn run_id ->
        send(owner, {:bulk_started, run_id})

        receive do
          ^gate -> {:ok, :done}
        end
      end,
      contact_schedule_operation: fn run_id ->
        send(owner, {:booking_ran, run_id})
        {:ok, :done}
      end
    })

    for n <- 1..6 do
      {:ok, job} = enqueue(:pass_prediction, "dispatch-bulk-#{n}")
      Jobs.Available.publish(job)
    end

    for _n <- 1..4, do: assert_receive({:bulk_started, _run_id}, 2_000)
    refute_receive {:bulk_started, _run_id}, 200

    {:ok, booking} = enqueue(:contact_schedule_operation, "dispatch-booking")
    Jobs.Available.publish(booking)
    assert_receive {:booking_ran, "dispatch-booking"}, 2_000
  end

  defp drain(acc) do
    case Jobs.claim_slots(4, 1) do
      %{shared: [], interactive: []} -> acc
      %{shared: shared, interactive: interactive} -> drain(acc ++ shared ++ interactive)
    end
  end

  defp enqueue(type, run_id), do: Jobs.enqueue(type, @mission, run_id, %{})

  defp bulk_backlog(count) do
    now = DateTime.utc_now()

    rows =
      for n <- 1..count do
        %{
          job_id: "job-bulk-#{n}-#{System.unique_integer([:positive])}",
          mission_id: @mission,
          job_type: "pass_prediction",
          priority: 1,
          run_id: "bulk-#{n}-#{System.unique_integer([:positive])}",
          status: "queued",
          payload: %{},
          attempt_count: 0,
          inserted_at: DateTime.add(now, n - count - 60, :second)
        }
      end

    {^count, _} = Repo.insert_all(BackgroundJobRow, rows)
  end

  defp start_job_runtime(handlers) do
    unique = make_ref()

    start_supervised!(
      {Cadence.Platform.Jobs.Supervisor,
       name: nil,
       dispatcher_name: {:global, {__MODULE__, :dispatcher, unique}},
       worker_supervisor_name: {:global, {__MODULE__, :worker_supervisor, unique}},
       runner: JobRunner.new(handlers)}
    )
  end
end
