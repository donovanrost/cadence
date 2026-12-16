defmodule Cadence.Management.FleetDirectory.Contracts.SourceEndpointRef do
  @moduledoc """
  A source endpoint's identity (ADR-026 section 4): its id, the spacecraft it belongs to (none for
  a mission-level endpoint), the SCID and source reference it carries, and its name.
  """

  @type t :: %__MODULE__{
          id: String.t(),
          spacecraft_id: String.t() | nil,
          scid: non_neg_integer() | nil,
          source_ref: String.t() | nil,
          display_name: String.t() | nil
        }

  @enforce_keys [:id]
  defstruct [:id, :spacecraft_id, :scid, :source_ref, :display_name]
end
