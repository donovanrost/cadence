defmodule Cadence.Platform.OperationalEvents.Contracts.Event do
  @moduledoc """
  Canonical operational event envelope.

  This is the domain boundary for facts that project into mission timelines, dashboard overlays,
  audit views and effective-interval projections. The envelope is opaque to the store: `payload`,
  `previous`, `current`, `metadata` and `scope` are maps the producing plane shapes and the reading
  layer interprets. A plane converts its own records into this envelope (its
  `Contracts.OperationalEvents` module) and registers its `kind`, `subject.kind` and
  `causality.source_record_kind` vocabulary (`Contracts.Vocabulary`); `new/2` rejects a value no
  registered vocabulary declares. The category, severity and actor kind are the envelope's own facets.
  """

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Registry

  @categories [
    :catalog,
    :runtime,
    :contact,
    :telemetry,
    :limits,
    :commanding,
    :comms,
    :data_source,
    :source_credential,
    :dashboard,
    :replay,
    :security
  ]

  @severities [:info, :warning, :error, :critical]
  @actor_kinds [:user, :service, :system, :replay]

  @type category ::
          :catalog
          | :runtime
          | :contact
          | :telemetry
          | :limits
          | :commanding
          | :comms
          | :data_source
          | :source_credential
          | :dashboard
          | :replay
          | :security

  @type severity :: :info | :warning | :error | :critical
  @type actor_kind :: :user | :service | :system | :replay

  @typedoc "A registered subject kind (see `Contracts.Vocabulary`)."
  @type subject_kind :: atom()

  @typedoc "A registered source record kind (see `Contracts.Vocabulary`)."
  @type source_record_kind :: atom()

  @type actor :: %{
          optional(:kind) => actor_kind(),
          optional(:id) => binary(),
          optional(:display_name) => binary(),
          optional(:auth_context) => map()
        }

  @type subject :: %{kind: subject_kind(), id: binary()}

  @type scope :: %{
          optional(:spacecraft_id) => binary(),
          optional(:contact_id) => binary(),
          optional(:logical_source) => atom() | binary(),
          optional(:source_binding_id) => binary(),
          optional(:source_endpoint_ref) => binary(),
          optional(:data_realm) => atom() | binary(),
          optional(:data_source_id) => binary(),
          optional(:replay_run_id) => binary(),
          optional(:dataset) => binary(),
          optional(:point_id) => binary(),
          optional(:limit_set_name) => binary(),
          optional(:scope_type) => atom() | binary(),
          optional(:scope_ref) => binary()
        }

  @type causality :: %{
          optional(:correlation_id) => binary(),
          optional(:causation_event_id) => binary(),
          optional(:source_record_kind) => source_record_kind(),
          optional(:source_record_id) => binary(),
          optional(:job_id) => binary(),
          optional(:replay_run_id) => binary(),
          optional(:import_run_id) => binary()
        }

  @type t :: %__MODULE__{
          event_id: binary(),
          organization_id: binary() | nil,
          mission_id: binary(),
          occurred_at: DateTime.t(),
          recorded_at: DateTime.t(),
          effective_at: DateTime.t() | nil,
          category: category(),
          kind: atom(),
          severity: severity() | nil,
          actor: actor(),
          subject: subject() | nil,
          scope: scope(),
          causality: causality(),
          payload: map(),
          previous: map(),
          current: map(),
          metadata: map()
        }

  defstruct [
    :event_id,
    :organization_id,
    :mission_id,
    :occurred_at,
    :recorded_at,
    :effective_at,
    :category,
    :kind,
    :severity,
    :subject,
    actor: %{kind: :system},
    scope: %{},
    causality: %{},
    payload: %{},
    previous: %{},
    current: %{},
    metadata: %{}
  ]

  @spec categories() :: [category()]
  def categories, do: @categories

  @doc """
  Builds an event from `attrs` (atom or string keys).

  `kind`, `subject.kind` and `causality.source_record_kind` must be declared by a registered
  vocabulary; pass an `OperationalEvents.snapshot/0` when building or decoding many events.
  """
  @spec new(map(), Registry.snapshot() | nil) :: t()
  def new(attrs, snapshot \\ nil) when is_map(attrs) do
    snapshot = snapshot || OperationalEvents.snapshot()
    occurred_at = fetch_required(attrs, :occurred_at)

    %__MODULE__{
      event_id: fetch_required(attrs, :event_id),
      organization_id:
        text_value(Map.get(attrs, :organization_id, Map.get(attrs, "organization_id"))),
      mission_id: fetch_required(attrs, :mission_id),
      occurred_at: occurred_at,
      recorded_at: Map.get(attrs, :recorded_at, Map.get(attrs, "recorded_at", occurred_at)),
      effective_at: Map.get(attrs, :effective_at, Map.get(attrs, "effective_at")),
      category: known_atom!(fetch_required(attrs, :category), @categories, :category),
      kind: Registry.kind!(snapshot, fetch_required(attrs, :kind)),
      severity:
        attrs
        |> Map.get(:severity, Map.get(attrs, "severity"))
        |> known_optional_atom!(@severities, :severity),
      actor: normalize_actor(Map.get(attrs, :actor, Map.get(attrs, "actor", %{kind: :system}))),
      subject: normalize_subject(Map.get(attrs, :subject, Map.get(attrs, "subject")), snapshot),
      scope: normalize_scope(Map.get(attrs, :scope, Map.get(attrs, "scope", %{}))),
      causality:
        normalize_causality(
          Map.get(attrs, :causality, Map.get(attrs, "causality", %{})),
          snapshot
        ),
      payload: map_value(Map.get(attrs, :payload, Map.get(attrs, "payload", %{}))),
      previous: map_value(Map.get(attrs, :previous, Map.get(attrs, "previous", %{}))),
      current: map_value(Map.get(attrs, :current, Map.get(attrs, "current", %{}))),
      metadata: map_value(Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{})))
    }
  end

  defp normalize_actor(actor) when is_map(actor) do
    actor
    |> map_value()
    |> normalize_known_optional(:kind, @actor_kinds, :actor_kind)
    |> normalize_text_optional(:id)
    |> normalize_text_optional(:display_name)
    |> compact()
  end

  defp normalize_actor(_actor), do: %{kind: :system}

  defp normalize_subject(nil, _snapshot), do: nil

  defp normalize_subject(subject, snapshot) when is_map(subject) do
    subject
    |> map_value()
    |> normalize_registered(:kind, :subject_kinds, snapshot, :subject_kind, :required)
    |> normalize_text_required(:id)
    |> compact()
  end

  defp normalize_scope(scope) when is_map(scope), do: map_value(scope) |> compact()
  defp normalize_scope(_scope), do: %{}

  defp normalize_causality(causality, snapshot) when is_map(causality) do
    causality
    |> map_value()
    |> normalize_text_optional(:correlation_id)
    |> normalize_text_optional(:causation_event_id)
    |> normalize_registered(
      :source_record_kind,
      :source_record_kinds,
      snapshot,
      :source_record_kind,
      :optional
    )
    |> normalize_text_optional(:source_record_id)
    |> normalize_text_optional(:job_id)
    |> normalize_text_optional(:replay_run_id)
    |> normalize_text_optional(:import_run_id)
    |> compact()
  end

  defp normalize_causality(_causality, _snapshot), do: %{}

  defp normalize_registered(map, key, set, snapshot, label, presence) do
    case {fetch_map_value(map, key), presence} do
      {{:ok, nil}, :optional} ->
        Map.delete(map, key)

      {{:ok, value}, _presence} ->
        put_normalized_value(map, key, Registry.known!(snapshot, set, value, label))

      {:error, :optional} ->
        map

      {:error, :required} ->
        raise KeyError, key: key, term: map
    end
  end
end
