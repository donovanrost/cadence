defmodule Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of ground networks (the operational event vocabulary of this feature):
  `provider_audit_recorded`, written by `GroundNetworks.ProviderAudit` through `Event.new/1` and
  registered here so the store accepts it.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  @impl true
  def kinds, do: [%{kind: :provider_audit_recorded, retention: :kept}]

  @impl true
  def subject_kinds, do: [:contact]

  @impl true
  def source_record_kinds, do: [:provider_audit_entry]
end
