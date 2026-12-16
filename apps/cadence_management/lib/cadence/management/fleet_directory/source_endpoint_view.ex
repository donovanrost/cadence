defmodule Cadence.Management.FleetDirectory.SourceEndpointView do
  @moduledoc false

  use Ecto.Schema

  alias Cadence.Management.FleetDirectory.Contracts.SourceEndpointRef

  @primary_key false
  @schema_prefix "management"
  schema "fleet_source_endpoint_directory" do
    field(:id, :string)
    field(:mission_id, :string)
    field(:organization_id, :string)
    field(:spacecraft_id, :string)
    field(:scid, :integer)
    field(:source_ref, :string)
    field(:display_name, :string)
  end

  @spec to_ref(%__MODULE__{}) :: SourceEndpointRef.t()
  def to_ref(%__MODULE__{} = row) do
    %SourceEndpointRef{
      id: row.id,
      spacecraft_id: row.spacecraft_id,
      scid: row.scid,
      source_ref: row.source_ref,
      display_name: row.display_name
    }
  end
end
