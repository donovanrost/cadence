defmodule Cadence.Management.FleetDirectory.Contracts.SpacecraftRef do
  @moduledoc """
  A spacecraft's identity, the part of the fleet every area needs (ADR-026 section 4): who it is,
  which mission and organization it belongs to, its SCID, and whether it is archived.
  """

  @type lifecycle_state :: :active | :archived

  @type t :: %__MODULE__{
          spacecraft_id: String.t(),
          mission_id: String.t(),
          organization_id: String.t() | nil,
          display_name: String.t(),
          scid: non_neg_integer() | nil,
          lifecycle_state: lifecycle_state()
        }

  @enforce_keys [:spacecraft_id, :mission_id, :display_name, :lifecycle_state]
  defstruct [
    :spacecraft_id,
    :mission_id,
    :organization_id,
    :display_name,
    :scid,
    :lifecycle_state
  ]

  @doc "Whether the spacecraft has been archived."
  @spec archived?(t()) :: boolean()
  def archived?(%__MODULE__{lifecycle_state: state}), do: state == :archived
end
