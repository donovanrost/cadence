defmodule Cadence.DataConnections.ManagedResourceOperations do
  @moduledoc "Control-plane executor and recovery boundary for managed resources."

  alias Cadence.DataConnections.DataSourceOperations.ManagedQuestDBProvisioningRuns

  alias Cadence.DataConnections.DataSourceOperations.TSDBBackendLifecycleJobs

  alias Cadence.DataConnections.ManagedResources
  alias Cadence.DataConnections.ManagedResources.Contracts.ManagedResourceRequest

  @spec request_tsdb_backend(binary(), ManagedResourceRequest.operation(), map(), keyword()) ::
          {:ok, struct(), struct()} | {:error, term()}
  def request_tsdb_backend(data_source_id, operation, attrs \\ %{}, opts \\ []) do
    with {:ok, request} <-
           ManagedResources.request_tsdb_backend(data_source_id, operation, attrs, opts),
         accept_result <- accept(request, attrs, opts) do
      case accept_result do
        {:ok, job} ->
          {:ok, request.data_source, job}

        {:error, reason} ->
          {:error, {:managed_resource_requested_but_not_enqueued, request.request_id, reason}}
      end
    end
  end

  @spec accept(ManagedResourceRequest.t(), map(), keyword()) :: {:ok, struct()} | {:error, term()}
  def accept(%ManagedResourceRequest{} = request, attrs \\ %{}, opts \\ []) do
    TSDBBackendLifecycleJobs.enqueue_for_source(
      request.data_source,
      request.operation,
      attrs,
      Keyword.put(opts, :run_id, request.request_id)
    )
  end

  @spec reconcile_tsdb_backend(binary(), map(), keyword()) :: {:ok, struct()} | {:error, term()}
  def reconcile_tsdb_backend(data_source_id, attrs \\ %{}, opts \\ []) do
    ManagedResources.reconcile_tsdb_backend(data_source_id, attrs, opts)
  end

  def retry_deployment_run(job_id) do
    case ManagedQuestDBProvisioningRuns.retry_failed(job_id) do
      {:error, {:unsupported_managed_questdb_provisioning_job, _job_type}} ->
        case TSDBBackendLifecycleJobs.retry_failed(job_id) do
          {:error, {:unsupported_tsdb_backend_lifecycle_job, job_type}} ->
            {:error, {:unsupported_deployment_job, job_type}}

          result ->
            result
        end

      result ->
        result
    end
  end

  def requeue_deployment_run(job_id) do
    case ManagedQuestDBProvisioningRuns.requeue_running(job_id) do
      {:error, {:unsupported_managed_questdb_provisioning_job, _job_type}} ->
        case TSDBBackendLifecycleJobs.requeue_running(job_id) do
          {:error, {:unsupported_tsdb_backend_lifecycle_job, job_type}} ->
            {:error, {:unsupported_deployment_job, job_type}}

          result ->
            result
        end

      result ->
        result
    end
  end
end
