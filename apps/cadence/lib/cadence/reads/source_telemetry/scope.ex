defmodule Cadence.Reads.SourceTelemetry.Scope do
  @moduledoc """
  Whether a source belongs to the mission (#698): the mission's own stores answer, under the caller's
  organization **and** mission, so an id of another mission or organization is not found even if an
  event carried it. Archived ground stations and transports are not found (the stores' own rule).
  """

  alias Cadence.Reads.OperationalState

  @spec verify(binary(), binary(), binary(), binary()) :: :ok | {:error, :source_not_found}
  def verify(organization_id, mission_id, kind, source_id) do
    if known?(organization_id, mission_id, kind, source_id),
      do: :ok,
      else: {:error, :source_not_found}
  end

  defp known?(org, mission, "ground_station", id),
    do: match?({:ok, _}, OperationalState.fetch_ground_station(org, mission, id))

  defp known?(org, mission, "transport", id),
    do: match?({:ok, _}, OperationalState.fetch_transport(org, mission, id))

  defp known?(org, mission, "source_endpoint", id),
    do: match?({:ok, _}, OperationalState.fetch_source_endpoint(org, mission, id))

  defp known?(org, mission, "link", id),
    do: match?({:ok, _}, OperationalState.fetch_link_assignment(org, mission, id))

  # A pass is a scheduled contact, or the realized one it became.
  defp known?(org, mission, "contact", id) do
    match?({:ok, _}, OperationalState.fetch_scheduled_contact(org, mission, id)) or
      match?({:ok, _}, OperationalState.fetch_realized_contact(org, mission, id))
  end

  defp known?(_org, _mission, _kind, _id), do: false
end
