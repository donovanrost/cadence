defmodule Cadence.Management.Activations.ActivationDecisionRow do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  alias Cadence.Management.Activations.ActivationDecision
  alias Cadence.Platform.JsonDocument

  @primary_key {:activation_decision_id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  @schema_prefix "management"
  schema "activation_decisions" do
    field(:activation_request_id, :string)
    field(:organization_id, :string)
    field(:mission_id, :string)
    field(:decision, Ecto.Enum, values: [:approved, :rejected, :withdrawn])
    field(:actor_kind, Ecto.Enum, values: [:user])
    field(:actor_id, :string)
    field(:actor_document, :map, default: %{})
    field(:reason, :string)
    field(:decided_at, :utc_datetime_usec)

    timestamps()
  end

  @fields [
    :activation_decision_id,
    :activation_request_id,
    :organization_id,
    :mission_id,
    :decision,
    :actor_kind,
    :actor_id,
    :actor_document,
    :reason,
    :decided_at
  ]

  # #521: a reason is required unless the decision is an approval (DecisionRecord's rule): a
  # change-set approval may carry no comment.
  def changeset(%ActivationDecision{} = decision) do
    changeset = cast(%__MODULE__{}, domain_attrs(decision), @fields)

    required =
      if get_field(changeset, :decision) in [:approved, "approved"],
        do: @fields -- [:reason],
        else: @fields

    validate_required(changeset, required)
  end

  def to_domain(%__MODULE__{} = row) do
    %ActivationDecision{
      activation_decision_id: row.activation_decision_id,
      activation_request_id: row.activation_request_id,
      organization_id: row.organization_id,
      mission_id: row.mission_id,
      decision: row.decision,
      actor_kind: row.actor_kind,
      actor_id: row.actor_id,
      actor_document: JsonDocument.unwrap_value(row.actor_document),
      reason: row.reason,
      decided_at: row.decided_at
    }
  end

  defp domain_attrs(decision) do
    decision
    |> Map.from_struct()
    |> Map.update!(:actor_document, &JsonDocument.wrap_value/1)
  end
end
