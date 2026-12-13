defmodule Cadence.Reads.MissionModels.ActiveBasis do
  @moduledoc """
  Read-only adaptation of the active Control generation into model evidence for screens: the
  active generation, the applied fleet and the active revision. The command authoring basis is
  Control's (`Cadence.Control.Commanding.ActiveBasis`).
  """

  alias Cadence.Control.ActivationGenerations
  alias Cadence.Control.ActivationGenerations.Receipts
  alias Cadence.Management.Catalog.FleetSnapshot

  @doc "Reads the immutable active generation for saved-versus-active configuration comparison."
  def fetch_activation(organization_id, mission_id),
    do: ActivationGenerations.fetch_active_activation(organization_id, mission_id)

  @doc "Reads the latest completed generation and its fleet entries for the requested spacecraft."
  def applied_fleet(organization_id, mission_id, spacecraft_ids) do
    with {activation, applied_at} <- Receipts.latest(organization_id, mission_id),
         {:ok, entries} <- FleetSnapshot.entries_for(activation.metadata, spacecraft_ids) do
      %{activation: activation, applied_at: applied_at, entries: entries}
    else
      _no_applied_fleet -> nil
    end
  end

  def active_revision_id(organization_id, mission_id) do
    case ActivationGenerations.fetch_active_activation(organization_id, mission_id) do
      {:ok, activation} -> get_in(activation.metadata, ["mission_model", "revision_id"])
      {:error, :no_active_binding_set} -> nil
    end
  end
end
