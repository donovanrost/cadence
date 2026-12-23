defmodule Cadence.Fleet.Activations do
  @moduledoc """
  Management-plane workflow for activation request and human approval.
  """

  import Ecto.Query

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Fleet.ActivationPolicy
  alias Cadence.Fleet.BindingSetHash
  alias Cadence.Fleet.ConfigurationReviews
  alias Cadence.Fleet.Governance
  alias Cadence.Platform.Accountability
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  alias Cadence.Fleet.Activations.{
    ActivationDecision,
    ActivationDecisionRow,
    ActivationRequest,
    ActivationRequestRow,
    Directory,
    Lifecycle
  }

  alias Cadence.Fleet.Activations.Contracts.ApprovedActivation

  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @change_classes [
    :observational,
    :mission_data_plane,
    :transport_provider,
    :command_safety,
    :identity_policy
  ]

  @doc "Authorizes the host review inbox and decisions without frontend installation authority."
  def authorize_review(%Scope{mission_id: scoped} = scope, mission_id)
      when is_binary(mission_id) and (is_nil(scoped) or scoped == mission_id) do
    Policy.authorize(scope, :approve_activation, %{
      organization_id: scope.organization_id,
      mission_id: mission_id
    })
  end

  def authorize_review(_scope, _mission_id), do: {:error, :invalid_activation_scope}

  @spec request(Scope.t(), binary(), binary(), pos_integer(), keyword()) ::
          {:ok, ActivationRequest.t()} | {:error, term()}
  def request(%Scope{} = current_scope, mission_id, binding_set_id, version, opts \\ [])
      when is_binary(mission_id) and is_binary(binding_set_id) and is_integer(version) and
             version > 0 and is_list(opts) do
    organization_id = current_scope.organization_id
    change_class = Keyword.get(opts, :change_class, :mission_data_plane)
    requested_at = now(opts)

    with :ok <- valid_change_class(change_class),
         :ok <- authorize_request(current_scope, mission_id, change_class),
         {:ok, requester_actor} <- actor(current_scope),
         {:ok, %BindingSet{} = binding_set} <-
           Governance.fetch_binding_set(
             organization_id,
             mission_id,
             binding_set_id,
             version
           ) do
      request =
        build_request(
          current_scope,
          binding_set,
          requester_actor,
          change_class,
          Keyword.get(opts, :metadata, %{}),
          requested_at
        )

      # The pending list refreshes on :activations_changed (api, L10). Inside a caller's
      # transaction this is a no-op; those callers announce it after their commit.
      with :ok <- expected_policy(request.policy_document, opts) do
        request
        |> persist_superseding()
        |> ScopedReadUpdates.publish_result(:activations_changed, organization_id, mission_id)
      end
    end
  end

  @spec approve(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, ActivationRequest.t(), ActivationDecision.t(), ApprovedActivation.t()}
          | {:error, term()}
  def approve(%Scope{} = current_scope, request_id, reason, opts \\ []) do
    decide(current_scope, request_id, :approved, reason, opts)
  end

  @doc "The requester withdraws a pending request (L10). See `Activations.Lifecycle.withdraw/3`."
  def withdraw(%Scope{} = scope, request_id, reason) do
    scope
    |> Lifecycle.withdraw(request_id, reason)
    |> case do
      {:ok, request, _decision} = result ->
        ScopedReadUpdates.publish(:activations_changed, scope.organization_id, request.mission_id)
        result

      error ->
        error
    end
  end

  @spec reject(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, ActivationRequest.t(), ActivationDecision.t()} | {:error, term()}
  def reject(%Scope{} = current_scope, request_id, reason, opts \\ []) do
    decide(current_scope, request_id, :rejected, reason, opts)
  end

  @spec fetch(Scope.t(), binary()) :: {:ok, ActivationRequest.t()} | {:error, term()}
  def fetch(%Scope{} = current_scope, request_id) when is_binary(request_id) do
    case Repo.get_by(ActivationRequestRow,
           activation_request_id: request_id,
           organization_id: current_scope.organization_id
         ) do
      nil -> {:error, :activation_request_not_found}
      row -> {:ok, ActivationRequestRow.to_domain(row)}
    end
  end

  @spec list(Scope.t(), binary(), keyword()) ::
          {:ok, [ActivationRequest.t()]} | {:error, term()}
  def list(%Scope{} = current_scope, mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    with :ok <- authorize_request(current_scope, mission_id, :mission_data_plane) do
      {:ok, list_requests(current_scope.organization_id, mission_id, opts)}
    end
  end

  @doc "Internal read boundary for projection-owned activation status."
  @spec latest_request(binary(), binary()) :: ActivationRequest.t() | nil
  def latest_request(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    organization_id
    |> list_requests(mission_id, limit: 1)
    |> List.first()
  end

  @doc "Latest review evidence for one spacecraft, without exposing persistence rows."
  def latest_spacecraft_request(organization_id, mission_id, spacecraft_id) do
    # Through the review's member table (indexed by spacecraft), not a scan of every request's metadata.
    shas = ConfigurationReviews.member_shas(organization_id, mission_id, spacecraft_id)

    row =
      from(request in ActivationRequestRow,
        where:
          request.organization_id == ^organization_id and request.mission_id == ^mission_id and
            fragment("? #>> '{value,configuration_review,review,sha256}'", request.metadata) in subquery(
              shas
            ),
        order_by: [desc: request.requested_at, desc: request.activation_request_id],
        limit: 1
      )
      |> Repo.one()

    if row, do: ActivationRequestRow.to_domain(row)
  end

  @spec fetch_approved(binary()) :: {:ok, ApprovedActivation.t()} | {:error, term()}
  def fetch_approved(request_id) when is_binary(request_id) do
    with %ActivationRequestRow{} = row <- Repo.get(ActivationRequestRow, request_id),
         :approved <- row.state do
      decisions = approved_decisions(request_id)
      {:ok, approved_handoff(row, decisions)}
    else
      nil -> {:error, :activation_request_not_found}
      _state -> {:error, :activation_request_not_approved}
    end
  end

  defp decide(current_scope, request_id, decision, reason, opts)
       when is_binary(request_id) and decision in [:approved, :rejected] and is_list(opts) do
    reason = reason |> to_string() |> String.trim()
    decided_at = now(opts)

    with :ok <- require_reason(reason),
         {:ok, approver_actor} <- human_approver(current_scope) do
      current_scope
      |> transact_decision(request_id, decision, approver_actor, reason, decided_at)
      |> decision_result(decision)
    end
  end

  defp decide(_scope, _request_id, _decision, _reason, _opts),
    do: {:error, :invalid_activation_decision}

  defp authorize_request(%Scope{mission_id: scoped} = scope, mission_id, change_class)
       when is_nil(scoped) or scoped == mission_id do
    Policy.authorize(scope, :request_activation, %{
      organization_id: scope.organization_id,
      mission_id: mission_id,
      change_class: change_class
    })
  end

  defp authorize_request(_scope, _mission_id, _change_class),
    do: {:error, :invalid_activation_scope}

  defp build_request(
         scope,
         binding_set,
         requester_actor,
         change_class,
         metadata,
         requested_at
       ) do
    policy = ActivationPolicy.evidence(scope.organization_id, binding_set.mission_id)
    approval_required? = policy["approval_required"]

    ActivationRequest.new(%{
      organization_id: scope.organization_id,
      mission_id: binding_set.mission_id,
      binding_set_id: binding_set.binding_set_id,
      binding_set_version: binding_set.version,
      binding_set_content_sha256: BindingSetHash.content_sha256(binding_set),
      change_class: change_class,
      state: request_state(approval_required?),
      requester_actor_kind: scope.actor_kind,
      requester_actor_id: requester_actor["id"],
      requester_actor_document: requester_actor,
      policy_document: policy,
      metadata: metadata,
      requested_at: requested_at,
      decided_at: decided_at(approval_required?, requested_at)
    })
  end

  @doc """
  An activation request made by applying a change set (DECISIONS #35/#36). It is approved
  only when the change set satisfied the activation policy: direct policy, or an independent
  review recorded in `approvals` (`[%{"actor", "comment", "decided_at"}]` from the change-set
  review, which `Cadence.Configuration` already checked was by none of its authors). The review
  is recorded as the request's decision. Runs inside the caller's transaction and publishes
  nothing.
  """
  @spec request_from_change_set(map()) :: {:ok, ActivationRequest.t()} | {:error, term()}
  def request_from_change_set(%{
        binding_set: %BindingSet{} = binding_set,
        requester: %{"kind" => kind, "id" => id} = requester,
        metadata: metadata,
        approvals: approvals
      }) do
    policy = ActivationPolicy.evidence(binding_set.organization_id, binding_set.mission_id)
    now = DateTime.utc_now()

    with :ok <- change_set_approval(policy, approvals),
         {:ok, request} <-
           persist_request(
             ActivationRequest.new(%{
               organization_id: binding_set.organization_id,
               mission_id: binding_set.mission_id,
               binding_set_id: binding_set.binding_set_id,
               binding_set_version: binding_set.version,
               binding_set_content_sha256: BindingSet.content_sha256(binding_set),
               change_class: :mission_data_plane,
               state: :approved,
               requester_actor_kind: if(kind == "service", do: :service, else: :user),
               requester_actor_id: id,
               requester_actor_document: requester,
               policy_document: policy,
               metadata: metadata,
               requested_at: now,
               decided_at: now
             })
           ),
         :ok <- record_change_set_approvals(request, approvals) do
      {:ok, request}
    end
  end

  defp change_set_approval(%{"approval_required" => true}, [_ | _]), do: :ok

  defp change_set_approval(%{"approval_required" => true}, _none),
    do: {:error, :activation_approval_required}

  defp change_set_approval(_policy, _approvals), do: :ok

  defp record_change_set_approvals(request, approvals) do
    Enum.reduce_while(approvals, :ok, fn %{"actor" => actor} = approval, :ok ->
      decision =
        ActivationDecision.new(%{
          activation_request_id: request.activation_request_id,
          organization_id: request.organization_id,
          mission_id: request.mission_id,
          decision: :approved,
          actor_kind: :user,
          actor_id: actor["id"],
          actor_document: actor,
          reason: approval["comment"],
          decided_at: DateTime.utc_now()
        })

      case decision |> ActivationDecisionRow.changeset() |> Repo.insert() do
        {:ok, _row} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # L10: a new request supersedes the older pending ones it replaces (Lifecycle), atomically.
  defp persist_superseding(request) do
    Repo.transaction(fn ->
      case persist_request(request) do
        {:ok, persisted} ->
          _superseded = Lifecycle.supersede_older(persisted)
          persisted

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  defp persist_request(request) do
    request
    |> ActivationRequestRow.changeset()
    |> Repo.insert()
    |> case do
      {:ok, row} -> {:ok, ActivationRequestRow.to_domain(row)}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp expected_policy(policy, opts) do
    token = Keyword.get(opts, :expected_policy_token, policy["settings_token"])
    required = Keyword.get(opts, :expected_approval_required, policy["approval_required"])

    if token == policy["settings_token"] and required == policy["approval_required"],
      do: :ok,
      else: {:error, :activation_policy_changed}
  end

  defp request_state(true), do: :approval_pending
  defp request_state(false), do: :approved

  defp decided_at(true, _requested_at), do: nil
  defp decided_at(false, requested_at), do: requested_at

  defp transact_decision(scope, request_id, decision, actor, reason, decided_at) do
    ActivationPolicy.with_stable_policy(scope.organization_id, fn ->
      {:ok, persist_decision(scope, request_id, decision, actor, reason, decided_at)}
    end)
  end

  defp persist_decision(scope, request_id, decision, actor, reason, decided_at) do
    with {:ok, request_row} <- lock_pending_request(scope, request_id),
         :ok <- authorize_decision(scope, request_row),
         :ok <- current_policy(decision, request_row),
         :ok <- distinct_approver(request_row, actor),
         {:ok, decision_row} <-
           insert_decision(request_row, request_id, decision, actor, reason, decided_at),
         {:ok, updated_request_row} <- update_decided_request(request_row, decision, decided_at) do
      {updated_request_row, decision_row}
    else
      {:error, error} -> Repo.rollback(error)
    end
  end

  # L10: reject never waits on the policy, so a request stuck under a changed one can go.
  defp current_policy(:rejected, _request_row), do: :ok

  defp current_policy(_decision, request_row) do
    ActivationPolicy.validate(
      request_row.organization_id,
      request_row.mission_id,
      JsonDocument.unwrap_value(request_row.policy_document)
    )
  end

  defp authorize_decision(scope, request_row) do
    authorize_review(scope, request_row.mission_id)
  end

  defp insert_decision(request_row, request_id, decision, actor, reason, decided_at) do
    request_row
    |> activation_decision(request_id, decision, actor, reason, decided_at)
    |> ActivationDecisionRow.changeset()
    |> Repo.insert()
  end

  defp activation_decision(request_row, request_id, decision, actor, reason, decided_at) do
    ActivationDecision.new(%{
      activation_request_id: request_id,
      organization_id: request_row.organization_id,
      mission_id: request_row.mission_id,
      decision: decision,
      actor_kind: :user,
      actor_id: actor["id"],
      actor_document: actor,
      reason: reason,
      decided_at: decided_at
    })
  end

  defp update_decided_request(request_row, decision, decided_at) do
    request_row
    |> ActivationRequestRow.state_changeset(decision, decided_at)
    |> Repo.update()
  end

  @doc """
  Whether `scope` may make `decision` on `request_id` now: the same checks a decision runs (a human
  approver, pending, authorized, the current policy for an approval, a distinct approver), with
  nothing recorded. Control's approve runs these BEFORE its apply preflight, so an authorization or
  separation refusal keeps its precedence; the decision re-checks them under its lock.
  """
  @spec decidable(Scope.t(), binary(), :approved | :rejected) :: :ok | {:error, term()}
  def decidable(%Scope{} = scope, request_id, decision) when decision in [:approved, :rejected] do
    with {:ok, actor} <- human_approver(scope),
         {:ok, row} <- pending_request(scope, request_id, false),
         :ok <- authorize_decision(scope, row),
         :ok <- current_policy(decision, row) do
      distinct_approver(row, actor)
    end
  end

  defp lock_pending_request(%Scope{} = scope, request_id),
    do: pending_request(scope, request_id, true)

  defp pending_request(%Scope{} = scope, request_id, lock?) do
    ActivationRequestRow
    |> where(
      [request],
      request.activation_request_id == ^request_id and
        request.organization_id == ^scope.organization_id
    )
    |> then(&if(lock?, do: lock(&1, "FOR UPDATE"), else: &1))
    |> Repo.one()
    |> case do
      nil -> {:error, :activation_request_not_found}
      %ActivationRequestRow{state: :approval_pending} = row -> {:ok, row}
      _row -> {:error, :activation_request_not_pending_approval}
    end
  end

  defp approved_decisions(request_id) do
    ActivationDecisionRow
    |> where(
      [decision],
      decision.activation_request_id == ^request_id and decision.decision == :approved
    )
    |> order_by([decision], asc: decision.decided_at, asc: decision.activation_decision_id)
    |> Repo.all()
  end

  defp list_requests(organization_id, mission_id, opts) do
    ActivationRequestRow
    |> where(
      [request],
      request.organization_id == ^organization_id and request.mission_id == ^mission_id
    )
    |> maybe_filter_state(Keyword.get(opts, :state))
    |> maybe_filter_binding_set(Keyword.get(opts, :binding_set_id))
    |> order_by([request], desc: request.requested_at, desc: request.activation_request_id)
    |> limit(^normalize_limit(Keyword.get(opts, :limit, 100)))
    |> Repo.all()
    |> Enum.map(&ActivationRequestRow.to_domain/1)
  end

  defp maybe_filter_state(query, nil), do: query

  defp maybe_filter_state(query, state) when state in [:approval_pending, :approved, :rejected],
    do: where(query, [request], request.state == ^state)

  defp maybe_filter_binding_set(query, nil), do: query

  defp maybe_filter_binding_set(query, binding_set_id) when is_binary(binding_set_id),
    do: where(query, [request], request.binding_set_id == ^binding_set_id)

  defp normalize_limit(limit) when is_integer(limit) and limit > 0, do: min(limit, 500)
  defp normalize_limit(_limit), do: 100

  defp approved_handoff(request_row, decision_rows) do
    %ApprovedActivation{
      activation_request_id: request_row.activation_request_id,
      organization_id: request_row.organization_id,
      mission_id: request_row.mission_id,
      binding_set_id: request_row.binding_set_id,
      binding_set_version: request_row.binding_set_version,
      binding_set_content_sha256: request_row.binding_set_content_sha256,
      change_class: request_row.change_class,
      requester_actor_document: JsonDocument.unwrap_value(request_row.requester_actor_document),
      approval_decision_ids: Enum.map(decision_rows, & &1.activation_decision_id),
      policy_document: JsonDocument.unwrap_value(request_row.policy_document),
      metadata: JsonDocument.unwrap_value(request_row.metadata),
      approved_at: request_row.decided_at
    }
  end

  defp decision_result({:ok, {request_row, decision_row}}, :approved) do
    request = ActivationRequestRow.to_domain(request_row)
    decision = ActivationDecisionRow.to_domain(decision_row)
    {:ok, request, decision, approved_handoff(request_row, [decision_row])}
  end

  defp decision_result({:ok, {request_row, decision_row}}, :rejected) do
    {:ok, ActivationRequestRow.to_domain(request_row),
     ActivationDecisionRow.to_domain(decision_row)}
  end

  defp decision_result({:error, reason}, _decision), do: {:error, reason}

  defp actor(%Scope{actor_kind: :user, user: user}) when not is_nil(user) do
    {:ok,
     %{
       "kind" => "user",
       "id" => user.user_id,
       "display_name" => user.display_name
     }}
  end

  defp actor(%Scope{actor_kind: :service, service_identity: identity})
       when not is_nil(identity) do
    {:ok,
     %{
       "kind" => "service",
       "id" => identity.service_identity_id,
       "display_name" => identity.display_name
     }}
  end

  defp actor(%Scope{}), do: {:error, :authenticated_actor_required}

  defp human_approver(%Scope{actor_kind: :user} = scope), do: actor(scope)

  defp human_approver(%Scope{actor_kind: :service}),
    do: {:error, :human_activation_approver_required}

  # #280: a service requester counts as the people accountable for it (its issuer and rotators); an
  # unknown set refuses. Activations refuse self-approval in every mode, so this does too.
  defp distinct_approver(request_row, approver_actor) do
    requester = {request_row.requester_actor_kind, request_row.requester_actor_id}

    request_row.organization_id
    |> Accountability.separate({:user, approver_actor["id"]}, [requester])
    |> Accountability.refusal(
      :activation_self_approval_forbidden,
      :activation_approver_authors_unknown
    )
  end

  defp valid_change_class(change_class) when change_class in @change_classes, do: :ok
  defp valid_change_class(_change_class), do: {:error, :invalid_activation_change_class}
  defp require_reason(""), do: {:error, :activation_decision_reason_required}
  defp require_reason(_reason), do: :ok

  defp now(opts) do
    datetime = Keyword.get(opts, :now, DateTime.utc_now())
    {microsecond, _precision} = datetime.microsecond
    %{datetime | microsecond: {microsecond, 6}}
  end

  @doc """
  One page of a mission's activation requests by tab, newest first, and whether more follow
  (`Directory.page/4`).
  """
  @spec requests_page(binary(), binary(), :pending | :decided, {DateTime.t(), binary()} | nil) ::
          {[ActivationRequest.t()], boolean()}
  def requests_page(organization_id, mission_id, tab, before),
    do: Directory.page(organization_id, mission_id, tab, before)

  @doc "A request of this mission (`fetch/2` checks only the organization)."
  @spec fetch_in_mission(binary(), binary(), binary()) ::
          {:ok, ActivationRequest.t()} | {:error, :activation_request_not_found}
  def fetch_in_mission(organization_id, mission_id, request_id),
    do: Directory.fetch(organization_id, mission_id, request_id)

  @doc "Each request's latest decision: `%{request_id => %{decision, actor, reason, decided_at}}`."
  @spec latest_decisions(binary(), binary(), [binary()]) :: %{binary() => map()}
  def latest_decisions(organization_id, mission_id, request_ids),
    do: Directory.decisions(organization_id, mission_id, request_ids)
end
