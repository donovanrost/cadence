defmodule Cadence.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Cadence.DataConnections.DataSourceOperations.ManagedQuestDBProvisioningJobs
  alias Cadence.DataConnections.DataSourceOperations.TSDBBackendLifecycleJobs
  alias Cadence.DataConnections.DataSources
  alias Cadence.Fleet.Supervisor, as: Fleet
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Retention, as: DataRetention
  alias Cadence.Platform.Accounts.EnvironmentAdminPolicy
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Drain
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Platform.Retention
  alias Cadence.RootComposition

  @impl true
  def start(_type, _args) do
    Drain.reset()
    composition = RootComposition.from_application()

    environment_admin_policy =
      :cadence_platform
      |> Application.get_env(:environment_admin, [])
      |> EnvironmentAdminPolicy.from_config()

    # The layers below start with their own applications (Reads' caches and supervisors in
    # `Cadence.Reads.Application`); the root's own processes follow them.
    children =
      background_job_children() ++
        retention_children() ++
        [{Drain, callback: fn -> drain_runtime(composition) end}] ++
        mission_recovery_children(composition)

    opts = [strategy: :one_for_one, name: Cadence.Supervisor]

    case Supervisor.start_link(children, opts) do
      {:ok, pid} ->
        case initialize_after_start(environment_admin_policy) do
          {:ok, _environment_admin} ->
            {:ok, pid}

          {:error, reason} ->
            Supervisor.stop(pid)
            {:error, reason}
        end

      other ->
        other
    end
  end

  @impl true
  def prep_stop(state) do
    if Process.whereis(Drain), do: Drain.run()
    state
  end

  defp drain_runtime(composition) do
    # Stop reconcilers, schedulers and provider-control callbacks before closing
    # data-plane admission. Database and archive resources stay alive to drain.
    with :ok <- terminate_areas(RootComposition.drain_order(composition)) do
      Engine.drain(composition.mission_runtime.runtime_process_namespace)
    end
  end

  # A child the node did not start (mission recovery turned off) has nothing to stop.
  defp terminate_areas(order) do
    Enum.reduce_while(order, :ok, fn {supervisor, child_id}, :ok ->
      case Supervisor.terminate_child(supervisor, child_id) do
        :ok -> {:cont, :ok}
        {:error, :not_found} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp initialize_after_start(environment_admin_policy) do
    maybe_bootstrap_data_sources()

    Auth.reconcile_environment_admin(environment_admin_policy)
  end

  defp maybe_bootstrap_data_sources do
    data_sources_config = Application.get_env(:cadence_reads, :data_sources, [])

    if Keyword.get(data_sources_config, :bootstrap_defaults?, false) do
      _ = DataSources.ensure_default_managed_sources!()
    end

    :ok
  end

  # Mission recovery starts after every area's processes (their applications start before this
  # one), so a recovered mission finds its schedulers, consumers and dispatcher already running.
  defp mission_recovery_children(composition) do
    Fleet.recovery_children(
      composition.fleet,
      Application.get_env(:cadence_fleet, :mission_control, [])
    )
  end

  # Retention for Platform's own tables (#694): one chunked sweeper per rule. Data's rules start
  # with Data (`Cadence.MissionRuntime.Supervisor`); what Data decides and Platform follows is passed in.
  defp retention_children do
    Retention.children(
      [
        Cadence.Platform.Jobs.Retention,
        Cadence.Platform.OperationalEvents.Retention
      ],
      Retention.settings(),
      DataRetention.platform_settings()
    )
  end

  defp background_job_children do
    if Application.get_env(:cadence_platform, :start_background_jobs, true) do
      job_runner =
        RootComposition.job_handlers()
        |> capture_data_source_job_policies()
        |> JobRunner.new()

      background_job_opts =
        :cadence_platform
        |> Application.get_env(:background_jobs, [])
        |> Keyword.put_new(:runner, job_runner)

      [{Cadence.Platform.Jobs.Supervisor, background_job_opts}]
    else
      []
    end
  end

  defp capture_data_source_job_policies(handlers) do
    handlers
    |> capture_data_source_job_policy(
      :managed_questdb_provisioning,
      ManagedQuestDBProvisioningJobs,
      :managed_questdb_provisioning
    )
    |> capture_data_source_job_policy(
      :tsdb_backend_lifecycle,
      TSDBBackendLifecycleJobs,
      :tsdb_backend_lifecycle
    )
  end

  defp capture_data_source_job_policy(handlers, job_type, module, config_key) do
    case Map.get(handlers, job_type) do
      {^module, :execute_enqueued_run} ->
        policy =
          :cadence_control
          |> Application.get_env(config_key, [])
          |> module.policy()

        Map.put(handlers, job_type, module.handler(policy))

      _custom_or_missing_handler ->
        handlers
    end
  end
end
