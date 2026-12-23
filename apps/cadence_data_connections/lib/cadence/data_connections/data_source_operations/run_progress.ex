defmodule Cadence.DataConnections.DataSourceOperations.RunProgress do
  @moduledoc """
  Turns a data-source run's job state change into the mission's `:data_source_runs_changed` read
  update (R93), so the console re-reads a source's runs when one advances instead of polling.

  Platform announces every durable job change (`Jobs.Contracts.Changed`). This process keeps the two job
  types that are data-source runs, takes the organization from the job's redacted payload, and
  publishes one read update for it. A run with no organization cannot be addressed to a mission
  channel; it is skipped.
  """

  use GenServer

  alias Cadence.DataConnections.DataSourceOperations.{
    ManagedQuestDBProvisioningRuns,
    TSDBBackendLifecycleJobs
  }

  alias Cadence.Platform.EventBus
  alias Cadence.Platform.Jobs.Contracts.{Changed, Job}
  alias Cadence.Platform.ScopedReadUpdates

  @topic {:cadence, :jobs, :changed}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) when is_list(opts) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc """
  Publishes the read update for `job` when it is a data-source run with an organization.
  Returns `:published` or `:ignored`.
  """
  @spec announce(Job.t()) :: :published | :ignored
  def announce(%Job{} = job) do
    case organization_id(job) do
      nil ->
        :ignored

      organization_id ->
        :ok =
          ScopedReadUpdates.publish(:data_source_runs_changed, organization_id, job.mission_id)

        :published
    end
  end

  @impl true
  def init(opts) do
    :ok = Changed.subscribe(Keyword.get(opts, :event_bus, EventBus))
    {:ok, %{}}
  end

  @impl true
  def handle_cast({:cadence_fact, @topic, %Changed{job: job}}, state) do
    _ = announce(job)
    {:noreply, state}
  end

  @impl true
  def handle_call({:cadence_fact, @topic, %Changed{job: job}}, _from, state) do
    _ = announce(job)
    {:reply, :ok, state}
  end

  defp organization_id(%Job{job_type: :managed_questdb_provisioning} = job),
    do: ManagedQuestDBProvisioningRuns.from_job(job).organization_id

  defp organization_id(%Job{job_type: :tsdb_backend_lifecycle} = job),
    do: TSDBBackendLifecycleJobs.from_job(job).organization_id

  defp organization_id(%Job{}), do: nil
end
