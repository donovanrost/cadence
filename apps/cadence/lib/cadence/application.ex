defmodule Cadence.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Cadence.Control.Contacts.ProviderClients.OutboundGuard
  alias Cadence.Control.DataSources.ManagedQuestDBProvisioningJobs
  alias Cadence.Control.DataSources.TSDBBackendLifecycleJobs
  alias Cadence.Data.Retention, as: DataRetention
  alias Cadence.Data.Runtime
  alias Cadence.Management.DataSources
  alias Cadence.Platform.Accounts.EnvironmentAdminPolicy
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Drain
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Platform.Observability
  alias Cadence.Platform.Retention
  alias Cadence.RootComposition

  @impl true
  def start(_type, _args) do
    Drain.reset()
    # A malformed or too-wide provider outbound allowlist stops the node here, not on each call.
    OutboundGuard.validate_config!()
    Observability.setup_repo_tracing()
    composition = RootComposition.from_application()

    environment_admin_policy =
      :cadence
      |> Application.get_env(:environment_admin, [])
      |> EnvironmentAdminPolicy.from_config()

    control_supervisor_opts =
      :cadence
      |> Application.get_env(:control_supervisor, [])
      |> Keyword.put(:composition, composition.control)

    children =
      [
        {Cadence.Platform.Supervisor, composition: composition.platform},
        # Node-wide, and after the repo: it writes pending watermarks when it stops (#690).
        Cadence.Data.Telemetry.Storage.WatermarkCoalescer,
        # The reads' cache of the history store's receipts (Fleet, a spacecraft's points).
        Cadence.Reads.DurableReceiptCache,
        # The reads' one per-revision cache of what the compiled plans yield: the monitoring plan,
        # what it monitors, the derived points (#1228).
        Cadence.Reads.RevisionPlans,
        Cadence.Reads.PointParameters,
        # Before the runtime: journal consumers subscribe to partitions' snapshot notices.
        Cadence.Data.Runtime.SemanticSnapshotNotifier,
        Cadence.Data.ProviderAdapters.TCPSocket.ConnectionStateSupervisor,
        {Cadence.Data.Runtime.Supervisor, composition: composition.data},
        {Cadence.Control.Supervisor, control_supervisor_opts},
        {Cadence.Reads.Supervisor, composition: composition.reads},
        {Cadence.Reads.Dashboards.Supervisor, composition: composition.reads}
      ] ++
        background_job_children() ++
        retention_children() ++
        questdb_retention_children() ++
        pass_prediction_children() ++
        ephemeris_upload_children() ++
        [{Drain, callback: fn -> drain_runtime(composition) end}]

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
    with :ok <-
           Supervisor.terminate_child(
             Cadence.Supervisor,
             composition.control.control_process_namespace.root_supervisor
           ) do
      Runtime.drain(composition.data.runtime_process_namespace)
    end
  end

  defp initialize_after_start(environment_admin_policy) do
    maybe_bootstrap_data_sources()

    Auth.reconcile_environment_admin(environment_admin_policy)
  end

  defp maybe_bootstrap_data_sources do
    data_sources_config = Application.get_env(:cadence, :data_sources, [])

    if Keyword.get(data_sources_config, :bootstrap_defaults?, false) do
      _ = DataSources.ensure_default_managed_sources!()
    end

    :ok
  end

  # The daily predicted-pass extension and prune (#891); jobs do the work.
  defp pass_prediction_children do
    config = Application.get_env(:cadence, :pass_prediction_maintenance, [])

    if Keyword.get(config, :enabled?, true),
      do: [
        {Cadence.Control.PassPrediction.Maintenance, Keyword.delete(config, :enabled?)}
      ],
      else: []
  end

  # The retry sweep for failed ephemeris uploads (#968); jobs do the work.
  defp ephemeris_upload_children do
    config = Application.get_env(:cadence, :ephemeris_upload_retries, [])

    if Keyword.get(config, :enabled?, true),
      do: [
        {Cadence.Control.Providers.EphemerisUploads.Retrier, Keyword.delete(config, :enabled?)}
      ],
      else: []
  end

  # Retention for the tables nothing else cleans (#694): one chunked sweeper per rule.
  defp retention_children do
    Retention.children(
      [
        Cadence.Platform.Jobs.Retention,
        Cadence.Data.Runtime.PartitionStreamKeys.Retention,
        Cadence.Data.IngressArchive.Retention,
        Cadence.Data.Telemetry.Storage.ObservationIdentityStates.Retention,
        Cadence.Data.SourceWatermarks.Retention,
        Cadence.Data.Protocol.RecordArchive.FileSystem.Retention,
        Cadence.Data.Protocol.RecordArchive.Quarantine.Retention,
        Cadence.Data.Protocol.RecordArchive.AnomalyRetention,
        Cadence.Platform.OperationalEvents.Retention
      ],
      Retention.settings(),
      # What Platform's rules need from Data's settings: Platform never reads them itself.
      DataRetention.platform_settings()
    )
  end

  # Retention for the QuestDB observation table (#693): only when that table is the store.
  defp questdb_retention_children do
    enabled? =
      :cadence
      |> Application.get_env(:telemetry_observation_retention, [])
      |> Keyword.get(:enabled?, false)

    writer = :cadence |> Application.get_env(:telemetry_storage, []) |> Keyword.get(:writer)

    if enabled? and writer == Cadence.Data.Telemetry.Storage.Writers.QuestDB,
      do: [Cadence.Data.Telemetry.Storage.QuestDB.RetentionJob],
      else: []
  end

  defp background_job_children do
    if Application.get_env(:cadence, :start_background_jobs, true) do
      job_runner =
        RootComposition.job_handlers()
        |> capture_data_source_job_policies()
        |> JobRunner.new()

      background_job_opts =
        :cadence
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
          :cadence
          |> Application.get_env(config_key, [])
          |> module.policy()

        Map.put(handlers, job_type, module.handler(policy))

      _custom_or_missing_handler ->
        handlers
    end
  end
end
