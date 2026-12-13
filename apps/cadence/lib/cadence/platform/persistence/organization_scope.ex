defmodule Cadence.Platform.Persistence.OrganizationScope do
  @moduledoc """
  Persistence helper for propagating `organization_id` onto mission-owned row
  schemas.

  This keeps the shared-schema backfill usable while the wider domain/runtime
  model still carries `mission_id` more broadly than `organization_id`.
  """

  import Ecto.Changeset

  alias Cadence.Platform.Missions

  @spec put_organization_id(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def put_organization_id(%Ecto.Changeset{} = changeset) do
    case {organization_id(changeset), mission_id(changeset)} do
      {organization_id, _mission_id} when is_binary(organization_id) and organization_id != "" ->
        changeset

      {nil, mission_id} when is_binary(mission_id) and mission_id != "" ->
        case fetch_organization_id(mission_id) do
          nil -> changeset
          organization_id -> put_change(changeset, :organization_id, organization_id)
        end

      _other ->
        changeset
    end
  end

  @spec organization_id_for_mission(binary()) :: binary() | nil
  def organization_id_for_mission(mission_id) when is_binary(mission_id) do
    fetch_organization_id(mission_id)
  end

  @doc "Checks an explicit row scope without materializing a mission domain object."
  @spec validate_mission_scope(binary(), binary()) :: :ok | {:error, :mission_not_found}
  def validate_mission_scope(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    case organization_id_for_mission(mission_id) do
      ^organization_id -> :ok
      _ -> {:error, :mission_not_found}
    end
  end

  defp organization_id(changeset), do: get_field(changeset, :organization_id)
  defp mission_id(changeset), do: get_field(changeset, :mission_id)

  defp fetch_organization_id(mission_id), do: Missions.organization_id_for_mission(mission_id)
end
