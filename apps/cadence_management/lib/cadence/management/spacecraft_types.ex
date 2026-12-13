defmodule Cadence.Management.SpacecraftTypes do
  @moduledoc """
  Spacecraft types (the console's Spacecraft Profiles): the per-kind configuration a spacecraft is
  pinned to.

  The top module of the SpacecraftTypes feature. Other layers ask it; the store behind it is
  internal. `Contracts.SpacecraftType` is the value type.
  """

  alias Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Management.SpacecraftTypes.SpacecraftTypeStore

  @doc "A mission's spacecraft types."
  @spec list_spacecraft_types(binary(), binary()) :: [SpacecraftType.t()]
  def list_spacecraft_types(organization_id, mission_id),
    do: SpacecraftTypeStore.list_spacecraft_types(organization_id, mission_id)

  @doc "One spacecraft type."
  @spec fetch_spacecraft_type(binary(), binary(), binary()) ::
          {:ok, SpacecraftType.t()} | {:error, term()}
  def fetch_spacecraft_type(organization_id, mission_id, spacecraft_type_id),
    do: SpacecraftTypeStore.fetch_spacecraft_type(organization_id, mission_id, spacecraft_type_id)

  @doc "Version history of one profile, newest first: `[%{version, created_at}]`."
  @spec list_spacecraft_type_version_history(binary(), binary(), binary()) :: [
          %{version: pos_integer(), created_at: DateTime.t()}
        ]
  def list_spacecraft_type_version_history(organization_id, mission_id, spacecraft_type_id),
    do:
      SpacecraftTypeStore.list_spacecraft_type_version_history(
        organization_id,
        mission_id,
        spacecraft_type_id
      )

  @doc "Persist spacecraft type versions."
  @spec persist_spacecraft_types(binary(), [SpacecraftType.t()]) ::
          {:ok, %{{binary(), pos_integer()} => SpacecraftType.t()}} | {:error, term()}
  def persist_spacecraft_types(organization_id, types),
    do: SpacecraftTypeStore.persist_spacecraft_types(organization_id, types)

  @doc "The distinct catalog revisions the mission's profiles pin (D3, #544). One query."
  @spec pinned_catalog_revision_ids(String.t(), String.t()) :: [String.t()]
  def pinned_catalog_revision_ids(organization_id, mission_id),
    do: SpacecraftTypeStore.pinned_catalog_revision_ids(organization_id, mission_id)

  @doc "Run `fun` with one memo for version lookups."
  @spec with_version_memo((-> result)) :: result when result: term()
  def with_version_memo(fun), do: SpacecraftTypeStore.with_version_memo(fun)
end
