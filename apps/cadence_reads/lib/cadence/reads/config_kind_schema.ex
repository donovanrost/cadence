defmodule Cadence.Reads.ConfigKindSchema do
  @moduledoc """
  Editable-field schemas for change-set kinds, in the same field shape as
  `Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Schema` (`path, label, type, unit, enum,
  range, default, required, help, visible_when`), so console edit forms are generated.

  Each kind describes its own form (`Cadence.Platform.ConfigKind.schema/2`): this module finds the
  kind among the registered ones (`Cadence.Management.Configuration.fetch_kind/1`) and asks it.
  A kind without a form (an override, the derived routes, a monitoring policy) is
  `{:error, :unknown_kind}`, as is a name no participant lists.
  """

  alias Cadence.Management.Configuration

  @doc "Fields for `kind`; the choices (providers, profiles, stations) come from the mission."
  @spec fields(binary(), binary(), binary()) :: {:ok, [map()]} | {:error, :unknown_kind}
  def fields(kind, organization_id, mission_id) do
    with {:ok, module} <- Configuration.fetch_kind(kind),
         true <- function_exported?(module, :schema, 2) do
      module.schema(organization_id, mission_id)
    else
      _no_form -> {:error, :unknown_kind}
    end
  end
end
