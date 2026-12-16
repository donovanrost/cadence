defmodule Cadence.Contacts.Bookings.Contracts.ProviderReservation do
  @moduledoc """
  Durable evidence and lifecycle state for one external provider reservation attempt.

  A reservation exists before Cadence mutates provider state. The preallocated
  Scheduled Contact ID and immutable route snapshot let reconciliation safely
  converge an ambiguous provider response after a process restart.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Contacts.Schedule.Contracts.KnownAtom
  alias Cadence.Platform.JsonDocument

  @type lifecycle_state ::
          :requesting
          | :pending
          | :confirmed
          | :active
          | :completed
          | :unknown
          | :rejected
          | :canceling
          | :canceled
          | :abandoned_by_archive
          | :failed

  @type t :: %__MODULE__{
          provider_reservation_id: binary(),
          organization_id: binary() | nil,
          mission_id: binary(),
          provider_id: binary(),
          provider_version: pos_integer(),
          provider_account_id: binary() | nil,
          provider_account_version: pos_integer() | nil,
          provider_account_grant_id: binary() | nil,
          provider_account_grant_version: pos_integer() | nil,
          contact_requirement_id: binary() | nil,
          contact_requirement_version: pos_integer() | nil,
          contact_plan_id: binary() | nil,
          contact_plan_version: pos_integer() | nil,
          contact_opportunity_snapshot_id: binary() | nil,
          transport_id: binary(),
          transport_version: pos_integer(),
          service_profile_ref: map(),
          delivery_profile_ref: map(),
          provider_profile_id: binary(),
          provider_profile_version: pos_integer(),
          scheduled_contact_id: binary(),
          provider_opportunity_ref: binary(),
          provider_contact_ref: binary() | nil,
          provider_revision: pos_integer(),
          idempotency_key: binary(),
          lifecycle_state: lifecycle_state(),
          provider_status: binary() | nil,
          pass_phase: atom(),
          delivery_state: atom(),
          delivery_descriptor_document: map(),
          spacecraft_id: binary(),
          provider_spacecraft_ref: binary(),
          source_endpoint_refs: [binary()],
          path_template_ids: [binary()],
          starts_at: DateTime.t(),
          ends_at: DateTime.t(),
          request_document: map(),
          response_document: map(),
          requested_snapshot_document: map(),
          provider_confirmed_snapshot_document: map(),
          cadence_accepted_snapshot_document: map(),
          last_error_document: map(),
          operator_review_document: map(),
          attempt_count: non_neg_integer(),
          last_reconciled_at: DateTime.t() | nil,
          metadata: map(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  # The aggregate intentionally mirrors every durable reservation binding and
  # observation so callers cannot mistake runtime evidence for control-plane
  # identity or collapse provider, pass, and delivery lifecycle state.
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :provider_reservation_id,
    :organization_id,
    :mission_id,
    :provider_id,
    :provider_version,
    :provider_account_id,
    :provider_account_version,
    :provider_account_grant_id,
    :provider_account_grant_version,
    :contact_requirement_id,
    :contact_requirement_version,
    :contact_plan_id,
    :contact_plan_version,
    :contact_opportunity_snapshot_id,
    :transport_id,
    :transport_version,
    :service_profile_ref,
    :delivery_profile_ref,
    :provider_profile_id,
    :provider_profile_version,
    :scheduled_contact_id,
    :provider_opportunity_ref,
    :provider_contact_ref,
    :provider_revision,
    :idempotency_key,
    :lifecycle_state,
    :provider_status,
    :pass_phase,
    :delivery_state,
    :spacecraft_id,
    :provider_spacecraft_ref,
    :starts_at,
    :ends_at,
    :last_reconciled_at,
    :inserted_at,
    :updated_at,
    source_endpoint_refs: [],
    path_template_ids: [],
    request_document: %{},
    response_document: %{},
    requested_snapshot_document: %{},
    provider_confirmed_snapshot_document: %{},
    cadence_accepted_snapshot_document: %{},
    delivery_descriptor_document: %{},
    last_error_document: %{},
    operator_review_document: %{},
    attempt_count: 0,
    resolution_evidence: %{},
    metadata: %{}
  ]

  @spec new(map()) :: t()
  def new(attrs) when is_map(attrs) do
    request_document = attrs |> get(:request_document, %{}) |> JsonDocument.encode()

    requested_snapshot =
      get(attrs, :requested_snapshot_document, requested_snapshot(request_document))

    %__MODULE__{
      provider_reservation_id:
        get(attrs, :provider_reservation_id, Ids.new("provider_reservation")),
      organization_id: get(attrs, :organization_id),
      mission_id: fetch!(attrs, :mission_id),
      provider_id: fetch!(attrs, :provider_id),
      provider_version: fetch!(attrs, :provider_version),
      provider_account_id: get(attrs, :provider_account_id),
      provider_account_version: get(attrs, :provider_account_version),
      provider_account_grant_id: get(attrs, :provider_account_grant_id),
      provider_account_grant_version: get(attrs, :provider_account_grant_version),
      contact_requirement_id: get(attrs, :contact_requirement_id),
      contact_requirement_version: get(attrs, :contact_requirement_version),
      contact_plan_id: get(attrs, :contact_plan_id),
      contact_plan_version: get(attrs, :contact_plan_version),
      contact_opportunity_snapshot_id: get(attrs, :contact_opportunity_snapshot_id),
      transport_id: fetch!(attrs, :transport_id),
      transport_version: fetch!(attrs, :transport_version),
      service_profile_ref: fetch!(attrs, :service_profile_ref),
      delivery_profile_ref: fetch!(attrs, :delivery_profile_ref),
      provider_profile_id: fetch!(attrs, :provider_profile_id),
      provider_profile_version: get(attrs, :provider_profile_version, 1),
      scheduled_contact_id: get(attrs, :scheduled_contact_id, Ids.new("scheduled_contact")),
      provider_opportunity_ref: fetch!(attrs, :provider_opportunity_ref),
      provider_contact_ref: get(attrs, :provider_contact_ref),
      provider_revision: get(attrs, :provider_revision, 1),
      idempotency_key: fetch!(attrs, :idempotency_key),
      lifecycle_state:
        attrs
        |> get(:lifecycle_state, :requesting)
        |> KnownAtom.provider_reservation_lifecycle_state!(),
      provider_status: get(attrs, :provider_status),
      pass_phase:
        attrs
        |> get(:pass_phase, :scheduled)
        |> KnownAtom.provider_pass_phase!(),
      delivery_state:
        attrs
        |> get(:delivery_state, :pending)
        |> KnownAtom.provider_delivery_state!(),
      spacecraft_id: fetch!(attrs, :spacecraft_id),
      provider_spacecraft_ref: fetch!(attrs, :provider_spacecraft_ref),
      source_endpoint_refs: get(attrs, :source_endpoint_refs, []),
      path_template_ids: get(attrs, :path_template_ids, []),
      starts_at: fetch!(attrs, :starts_at),
      ends_at: fetch!(attrs, :ends_at),
      request_document: request_document,
      response_document: attrs |> get(:response_document, %{}) |> JsonDocument.encode(),
      requested_snapshot_document: JsonDocument.encode(requested_snapshot),
      provider_confirmed_snapshot_document:
        attrs
        |> get(:provider_confirmed_snapshot_document, requested_snapshot)
        |> JsonDocument.encode(),
      cadence_accepted_snapshot_document:
        attrs
        |> get(:cadence_accepted_snapshot_document, requested_snapshot)
        |> JsonDocument.encode(),
      delivery_descriptor_document:
        attrs |> get(:delivery_descriptor_document, %{}) |> JsonDocument.encode(),
      last_error_document: attrs |> get(:last_error_document, %{}) |> JsonDocument.encode(),
      operator_review_document:
        attrs |> get(:operator_review_document, %{}) |> JsonDocument.encode(),
      attempt_count: get(attrs, :attempt_count, 0),
      last_reconciled_at: get(attrs, :last_reconciled_at),
      resolution_evidence: get(attrs, :resolution_evidence, %{}) |> JsonDocument.encode(),
      metadata: attrs |> get(:metadata, %{}) |> JsonDocument.encode(),
      inserted_at: get(attrs, :inserted_at),
      updated_at: get(attrs, :updated_at)
    }
  end

  defp get(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp fetch!(attrs, key) do
    case get(attrs, key) do
      nil -> raise KeyError, key: key, term: attrs
      value -> value
    end
  end

  defp requested_snapshot(%{"provider_request" => provider_request})
       when is_map(provider_request),
       do: provider_request

  defp requested_snapshot(request_document), do: request_document

  @doc """
  Split for ux U56 so the console never guesses whether a string is quotable: `provider_reason` is
  the provider's own words (a status_reason detail) or nil, and `provider_reason_code` a code (the
  status category, or Cadence's validation reason) or nil.
  """
  @spec provider_reason(t() | term()) :: %{binary() => binary() | nil}
  def provider_reason(%__MODULE__{last_error_document: error}) when is_map(error) do
    case error["reason"] do
      %{} = reason ->
        %{"provider_reason" => reason["detail"], "provider_reason_code" => reason["category"]}

      code when is_binary(code) ->
        %{"provider_reason" => nil, "provider_reason_code" => code}

      _none ->
        %{"provider_reason" => nil, "provider_reason_code" => error["category"]}
    end
  end

  def provider_reason(_reservation),
    do: %{"provider_reason" => nil, "provider_reason_code" => nil}
end
