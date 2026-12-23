defmodule Cadence.Fleet.Directory.SpacecraftView do
  @moduledoc false

  use Ecto.Schema

  alias Cadence.Fleet.Directory.Contracts.SpacecraftRef

  @primary_key false
  @schema_prefix "fleet"
  schema "fleet_spacecraft_directory" do
    field(:spacecraft_id, :string)
    field(:mission_id, :string)
    field(:organization_id, :string)
    field(:display_name, :string)
    field(:scid, :integer)
    field(:lifecycle_state, :string)
    field(:spacecraft_type_id, :string)
    field(:plane, :integer)
  end

  @spec to_ref(%__MODULE__{}) :: SpacecraftRef.t()
  def to_ref(%__MODULE__{} = row) do
    %SpacecraftRef{
      spacecraft_id: row.spacecraft_id,
      mission_id: row.mission_id,
      organization_id: row.organization_id,
      display_name: row.display_name,
      scid: row.scid,
      lifecycle_state: if(row.lifecycle_state == "archived", do: :archived, else: :active)
    }
  end
end
