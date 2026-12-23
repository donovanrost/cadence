defmodule Cadence.Platform.Jobs.ChangedTest do
  use Cadence.DataCase, async: false

  alias Cadence.Platform.EventBus
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.Contracts.{Changed, Job}

  defmodule Collector do
    @moduledoc false
    use GenServer

    def start_link(test_pid), do: GenServer.start_link(__MODULE__, test_pid)
    def init(test_pid), do: {:ok, test_pid}

    def handle_call({:cadence_fact, _topic, %Changed{job: job}}, _from, test_pid) do
      send(test_pid, {:changed, job.job_id, job.status})
      {:reply, :ok, test_pid}
    end

    def handle_cast({:cadence_fact, _topic, %Changed{job: job}}, test_pid) do
      send(test_pid, {:changed, job.job_id, job.status})
      {:noreply, test_pid}
    end
  end

  setup do
    {:ok, collector} = start_supervised({Collector, self()})
    :ok = EventBus.subscribe({:cadence, :jobs, :changed}, collector)
    :ok
  end

  defp enqueue do
    mission = "mission-changed-#{Ecto.UUID.generate()}"
    persist_mission_scope("org-changed-#{Ecto.UUID.generate()}", mission)
    {:ok, job} = Jobs.enqueue(:catalog_import_run, mission, Ecto.UUID.generate(), %{})
    assert_receive {:changed, id, :queued}
    assert id == job.job_id
    job
  end

  test "each committed transition publishes one fact with the new status" do
    job = enqueue()
    id = job.job_id

    assert %{shared: [%Job{job_id: ^id}]} = Jobs.claim_slots(5, 0)
    assert_receive {:changed, ^id, :running}

    assert {:ok, _} = Jobs.record_execution_result(%{job | status: :running}, {:error, :boom})
    assert_receive {:changed, ^id, :failed}

    assert {:ok, _} = Jobs.retry_failed_job(id)
    assert_receive {:changed, ^id, :queued}

    assert %{shared: [_]} = Jobs.claim_slots(5, 0)
    assert_receive {:changed, ^id, :running}
    assert {:ok, _} = Jobs.requeue_running_job(id)
    assert_receive {:changed, ^id, :queued}

    assert %{shared: [_]} = Jobs.claim_slots(5, 0)
    assert_receive {:changed, ^id, :running}
    assert {:ok, _} = Jobs.record_execution_result(%{job | status: :running}, {:ok, :done})
    assert_receive {:changed, ^id, :completed}

    refute_received {:changed, ^id, _}
  end

  test "recovery after a restart announces the jobs it moved" do
    job = enqueue()
    id = job.job_id
    assert %{shared: [_]} = Jobs.claim_slots(5, 0)
    assert_receive {:changed, ^id, :running}

    Jobs.recover_running_jobs(fn _type -> false end)
    assert_receive {:changed, ^id, :outcome_unknown}
  end

  test "a failed update announces nothing" do
    job = enqueue()
    ghost = %{job | job_id: "job-missing", status: :running}
    assert {:error, :job_not_found} = Jobs.record_execution_result(ghost, {:ok, :done})
    refute_received {:changed, "job-missing", _}
  end

  test "the announcement is one publish: no statement, and cheap with no subscriber" do
    job = enqueue()
    test_pid = self()
    handler = "jobs-changed-cost-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:cadence, :repo, :query],
        fn _event, _m, _meta, _config -> send(test_pid, :statement) end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    assert :ok = Changed.publish(job)
    refute_received :statement

    # With nobody subscribed the bus answers a lookup and delivers nothing.
    stop_supervised!(Collector)
    {micros, _} = :timer.tc(fn -> Enum.each(1..1_000, fn _ -> Changed.publish(job) end) end)
    IO.puts("Jobs.Changed.publish, no subscriber: #{Float.round(micros / 1_000, 2)} us each")
    refute_received :statement
    assert micros / 1_000 < 1_000
  end
end
