defmodule Cadence.DataConnections.DataSourceOperations.RunProgressTest do
  use ExUnit.Case, async: false

  alias Cadence.DataConnections.DataSourceOperations.RunProgress
  alias Cadence.Platform.Jobs.Contracts.{Changed, Job}
  alias Cadence.Platform.ScopedReadUpdates

  @org "org-run-progress"
  @mission "mission-run-progress"

  setup do
    :ok = ScopedReadUpdates.subscribe(:data_source_runs_changed, @org, @mission)
  end

  defp job(type, payload, status \\ :running),
    do:
      Job.new(%{
        mission_id: @mission,
        job_type: type,
        run_id: "run-1",
        payload: payload,
        status: status
      })

  test "a provisioning run's change is one read update for its mission" do
    assert RunProgress.announce(job(:managed_questdb_provisioning, %{"organization_id" => @org})) ==
             :published

    assert_receive {:data_source_runs_changed, @org, @mission}
    refute_receive {:data_source_runs_changed, _, _}, 20
  end

  test "a backend lifecycle run's change is one read update for its mission" do
    payload = %{"organization_id" => @org, "data_source_id" => "s-1"}
    assert RunProgress.announce(job(:tsdb_backend_lifecycle, payload, :failed)) == :published
    assert_receive {:data_source_runs_changed, @org, @mission}
  end

  test "another job type, or a run with no organization, announces nothing" do
    assert RunProgress.announce(job(:catalog_import_run, %{"organization_id" => @org})) ==
             :ignored

    assert RunProgress.announce(job(:managed_questdb_provisioning, %{})) == :ignored
    refute_receive {:data_source_runs_changed, _, _}, 20
  end

  test "the process turns a Jobs.Changed fact into the read update" do
    {:ok, pid} = RunProgress.start_link(name: nil)
    job = job(:managed_questdb_provisioning, %{"organization_id" => @org})
    :ok = GenServer.call(pid, {:cadence_fact, {:cadence, :jobs, :changed}, %Changed{job: job}})
    assert_receive {:data_source_runs_changed, @org, @mission}
  end
end
