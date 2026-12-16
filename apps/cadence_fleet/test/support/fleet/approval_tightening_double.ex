defmodule Cadence.TestSupport.ApprovalTighteningDouble do
  @moduledoc """
  The Fleet app's test double for the approval-tightening hook
  (`Cadence.Fleet.Governance.Contracts.ApprovalTightening`): a tightening suspends nothing. The
  real implementation, which suspends automation grants, is Contact planning's and registered by
  the apps that hold it; its own tests pin the suspension.
  """

  @behaviour Cadence.Fleet.Governance.Contracts.ApprovalTightening

  @impl true
  def preview(_organization_id, _mission_ids, _acknowledged, _opts), do: :ok

  @impl true
  def apply(_scope, _organization_id, _mission_ids, _level, _revision, _opts), do: {:ok, []}
end
