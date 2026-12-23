defmodule Cadence.Commanding.Queue do
  @moduledoc """
  Control's command queueing, release and verification: the public surface other features, the
  console and Reads call.

  The queue holds what `Commanding.Requests` approved (`Commanding.Requests.Contracts.ApprovedCommand`),
  releases it onto a contact through the data plane (`Cadence.Commanding.Uplink`), and follows each
  release to a verified outcome. The release, the lanes, the verifiers and the group workflows
  live in this feature's modules; this module holds the entry points other features use and the
  reads of the commanding records.
  """

  alias Cadence.Commanding.Queue.ActiveBasis
  alias Cadence.Commanding.Queue.Brief
  alias Cadence.Commanding.Queue.CommandDrafts
  alias Cadence.Commanding.Queue.CommandVerifierInstance

  alias Cadence.Commanding.Queue.Contracts.{CommandQueueEntry, CommandReleaseAttempt}

  alias Cadence.Commanding.CommandGroups.GroupRelease
  alias Cadence.Commanding.ProcessNamespace
  alias Cadence.Commanding.Queue.EncodingPreview
  alias Cadence.Commanding.Queue.HealthSample
  alias Cadence.Commanding.Queue.OpenRequests
  alias Cadence.Commanding.Queue.Release
  alias Cadence.Commanding.Queue.ReleaseResolution
  alias Cadence.Commanding.Queue.ReleaseStore
  alias Cadence.Commanding.Queue.ReleaseTargetGuard
  alias Cadence.Commanding.Queue.RequestBasis
  alias Cadence.Commanding.Queue.RequestQueueStore
  alias Cadence.Commanding.Queue.RequestStore
  alias Cadence.Commanding.Queue.VerifierStore
  alias Cadence.Commanding.Requests.Contracts.CommandRequest
  alias Cadence.Commanding.Uplink.Runtime.Transmission
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.GroundNetwork.ProviderEvidenceStore
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.{PreparedSendEvidence, ResolutionEvidence}

  @doc "Reviews the complete durable stream basis for a prepared physical send."
  def review_prepared_send(%Scope{} = scope, mission, id) do
    with :ok <- authorize_reconciliation(scope, mission) do
      Transmission.review_prepared_send(
        scope.organization_id,
        mission,
        id,
        reconciliation_options(scope.organization_id, mission)
      )
    end
  end

  @doc "Audits exact-frame evidence without releasing lane/stream holds or granting readiness."
  def reconcile_prepared_send(%Scope{} = scope, mission, id, attrs) do
    with :ok <- authorize_reconciliation(scope, mission),
         {:ok, evidence} <-
           PreparedSendEvidence.new(Scope.audit_actor(scope), attrs),
         :ok <- validate_prepared_provider_evidence(scope.organization_id, evidence) do
      Transmission.reconcile_prepared_send(
        scope.organization_id,
        mission,
        id,
        evidence,
        reconciliation_options(scope.organization_id, mission)
      )
    end
  end

  defp reconciliation_options(organization, mission) do
    [
      attempt_basis: fn ids ->
        Map.new(ids, fn id -> {id, ReleaseStore.fetch(organization, mission, id)} end)
      end
    ]
  end

  defp validate_prepared_provider_evidence(
         organization,
         %{"provider_evidence_id" => id} = evidence
       )
       when is_binary(id) do
    with {:ok, stored} <- ProviderEvidenceStore.fetch(organization, id),
         true <- stored.content_sha256 == evidence["evidence_sha256"] do
      :ok
    else
      _ -> {:error, :provider_evidence_mismatch}
    end
  end

  defp validate_prepared_provider_evidence(_organization, _evidence), do: :ok

  defp authorize_reconciliation(scope, mission) do
    Policy.authorize(scope, :reconcile_prepared_send, %{
      organization_id: scope.organization_id,
      mission_id: mission
    })
  end

  @doc "Returns the immutable basis token and current evidence for release resolution."
  def review_release_resolution(%Scope{} = scope, mission, id) do
    with :ok <-
           Policy.authorize(scope, :resolve_command_release, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }) do
      ReleaseResolution.review(scope.organization_id, mission, id)
    end
  end

  @doc "Records scoped evidence and resolves the original claim; unknown outcomes keep the lane held."
  def resolve_release_attempt(%Scope{} = scope, mission, id, attrs) do
    with :ok <-
           Policy.authorize(scope, :resolve_command_release, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         {:ok, evidence} <- ResolutionEvidence.new(Scope.audit_actor(scope), attrs) do
      Release.resolve_release_attempt(scope.organization_id, mission, id, evidence)
    end
  end

  @doc "Release an armed group onto a named contact (U46): `GroupRelease.release/5`."
  def release_group_to_contact(
        scope,
        mission_id,
        command_group_id,
        realized_contact_id,
        opts \\ []
      ) do
    GroupRelease.release(scope, mission_id, command_group_id, realized_contact_id, opts)
  end

  @doc "A contact that can carry released commands is available: kick the lanes waiting for it."
  @spec notify_release_target_available(RealizedContact.t(), ProcessNamespace.t()) :: :ok
  def notify_release_target_available(
        %RealizedContact{} = realized_contact,
        %ProcessNamespace{} = process_namespace \\ ProcessNamespace.default()
      ) do
    Release.notify_release_target_available(realized_contact, process_namespace)
  end

  @doc "Evaluates telemetry samples against the pending verifiers and settles what they decide."
  def evaluate_command_verifiers(telemetry_samples, %ProcessNamespace{} = process_namespace) do
    Release.evaluate_command_verifiers(telemetry_samples, process_namespace)
  end

  @doc "Evaluates transport records against the pending verifiers and settles what they decide."
  def evaluate_transport_command_verifiers(
        transport_capability_records,
        transport_action_requests,
        %ProcessNamespace{} = process_namespace
      ) do
    Release.evaluate_transport_command_verifiers(
      transport_capability_records,
      transport_action_requests,
      process_namespace
    )
  end

  @spec fetch_command_request(binary(), binary(), binary()) ::
          {:ok, CommandRequest.t()} | {:error, term()}
  def fetch_command_request(organization_id, mission_id, command_request_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(command_request_id) do
    RequestStore.fetch_request(organization_id, mission_id, command_request_id)
  end

  @spec list_command_requests(binary(), binary(), keyword()) :: [CommandRequest.t()]
  def list_command_requests(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    RequestStore.list_requests(organization_id, mission_id, opts)
  end

  @doc """
  Ids of the requests that can be failed or uncertain with a transition at or after `since`
  (`OpenRequests.failed_since/3`): the action queue's failure window.
  """
  @spec failed_command_request_ids(binary(), binary(), DateTime.t()) :: [binary()]
  def failed_command_request_ids(organization_id, mission_id, %DateTime{} = since)
      when is_binary(organization_id) and is_binary(mission_id),
      do: OpenRequests.failed_since(organization_id, mission_id, since)

  @doc "`OpenRequests.counts/4`: the mission's command counts by status, in one statement."
  @spec open_command_counts(binary(), binary(), DateTime.t(), DateTime.t()) ::
          %{atom() => non_neg_integer()}
  def open_command_counts(organization_id, mission_id, %DateTime{} = now, %DateTime{} = since)
      when is_binary(organization_id) and is_binary(mission_id),
      do: OpenRequests.counts(organization_id, mission_id, now, since)

  @doc "`RequestStore.newest_by_pair/5`: the newest requests of each (endpoint, command) pair."
  @spec newest_command_requests_by_pair(binary(), binary(), [binary()], [binary()], pos_integer()) ::
          %{{binary(), binary()} => [CommandRequest.t()]}
  def newest_command_requests_by_pair(organization_id, mission_id, refs, command_ids, per_pair) do
    RequestStore.newest_by_pair(organization_id, mission_id, refs, command_ids, per_pair)
  end

  @spec fetch_command_queue_entry(binary(), binary(), binary()) ::
          {:ok, CommandQueueEntry.t()} | {:error, term()}
  def fetch_command_queue_entry(organization_id, mission_id, command_queue_entry_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(command_queue_entry_id) do
    RequestQueueStore.fetch_queue_entry(organization_id, mission_id, command_queue_entry_id)
  end

  @spec list_command_queue_entries(binary(), binary(), keyword()) :: [CommandQueueEntry.t()]
  def list_command_queue_entries(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    RequestQueueStore.list_queue_entries(organization_id, mission_id, opts)
  end

  @doc "What the mission health sampler reads of the queue, bounded: `HealthSample`."
  @spec health_sample(binary(), binary(), DateTime.t(), DateTime.t()) :: HealthSample.t()
  def health_sample(organization_id, mission_id, %DateTime{} = now, %DateTime{} = since),
    do: HealthSample.load(organization_id, mission_id, now, since)

  @spec fetch_command_release_attempt(binary(), binary(), binary()) ::
          {:ok, CommandReleaseAttempt.t()} | {:error, term()}
  def fetch_command_release_attempt(organization_id, mission_id, command_release_attempt_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(command_release_attempt_id) do
    ReleaseStore.fetch(organization_id, mission_id, command_release_attempt_id)
  end

  @spec list_command_release_attempts(binary(), binary(), keyword()) :: [
          CommandReleaseAttempt.t()
        ]
  def list_command_release_attempts(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    ReleaseStore.list(organization_id, mission_id, opts)
  end

  @spec fetch_command_verifier_instance(binary(), binary(), binary()) ::
          {:ok, CommandVerifierInstance.t()} | {:error, term()}
  def fetch_command_verifier_instance(organization_id, mission_id, command_verifier_instance_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(command_verifier_instance_id) do
    VerifierStore.fetch(organization_id, mission_id, command_verifier_instance_id)
  end

  @spec list_command_verifier_instances(binary(), binary(), keyword()) :: [
          CommandVerifierInstance.t()
        ]
  def list_command_verifier_instances(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    VerifierStore.list(organization_id, mission_id, opts)
  end

  # Drafts, briefs and the basis a stored request runs against. The group workflows are
  # `Cadence.Commanding.CommandGroups`.

  @doc "The caller's saved command draft; see `CommandDrafts.fetch/2`."
  def fetch_command_draft(scope, mission_id), do: CommandDrafts.fetch(scope, mission_id)

  @doc "Saves the caller's command draft; see `CommandDrafts.put/4`."
  def put_command_draft(scope, mission_id, document, expected_revision),
    do: CommandDrafts.put(scope, mission_id, document, expected_revision)

  @doc "Deletes the caller's command draft; see `CommandDrafts.delete/2`."
  def delete_command_draft(scope, mission_id), do: CommandDrafts.delete(scope, mission_id)

  @doc "The release brief of a group; see `Brief.for_group/4`."
  def command_group_brief(scope, mission_id, group_id, opts \\ []),
    do: Brief.for_group(scope, mission_id, group_id, opts)

  @doc "The encoding preview of a group; see `EncodingPreview.for_group/3`."
  def preview_group_encoding(scope, mission_id, group_id),
    do: EncodingPreview.for_group(scope, mission_id, group_id)

  # The basis a stored request runs against, and the command catalog on the active generation.

  @doc "What stored requests run against, keyed by pair; see `RequestBasis.resolve_keyed/3`."
  def resolve_request_bases(organization_id, mission_id, requests),
    do: RequestBasis.resolve_keyed(organization_id, mission_id, requests)

  @doc "What one stored request runs against; see `RequestBasis.resolve_basis_of/3`."
  def resolve_request_basis(organization_id, mission_id, request),
    do: RequestBasis.resolve_basis_of(organization_id, mission_id, request)

  @doc "Runs `operation` on the active command catalog; see `ActiveBasis.with_command_catalog/3`."
  def with_command_catalog(organization_id, mission_id, operation),
    do: ActiveBasis.with_command_catalog(organization_id, mission_id, operation)

  @doc "The live release target of a source endpoint; see `ReleaseTargetGuard.target/3`."
  def release_target(organization_id, mission_id, source_endpoint_ref),
    do: ReleaseTargetGuard.target(organization_id, mission_id, source_endpoint_ref)
end
