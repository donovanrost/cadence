defmodule Cadence.Management.MissionModels.Contracts.LockedRevision do
  @moduledoc """
  A mission-model revision held FOR UPDATE inside a decision's transaction
  (`MissionModels.with_locked_revision/4`): what the decision (`ModelRevisionDecisions`) reads of
  the row, and the row itself as an opaque handle that only `MissionModels` opens (to apply a
  status change with `MissionModels.transition_revision/4`).
  """

  @enforce_keys [:organization_id, :mission_id, :revision_id, :status, :revision, :row]
  defstruct [
    :organization_id,
    :mission_id,
    :revision_id,
    :status,
    :approved_by,
    :approved_at,
    :content_sha256,
    :revision,
    :row
  ]

  @type t :: %__MODULE__{
          organization_id: binary(),
          mission_id: binary(),
          revision_id: binary(),
          status: binary(),
          approved_by: term(),
          approved_at: DateTime.t() | nil,
          content_sha256: binary() | nil,
          revision: Cadence.Catalog.MissionModel.Revision.t(),
          row: term()
        }
end
