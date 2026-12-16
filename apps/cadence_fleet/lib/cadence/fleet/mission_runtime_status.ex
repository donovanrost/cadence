defmodule Cadence.Fleet.MissionRuntimeStatus do
  @moduledoc """
  The `runtime` key of `/missions/:id/counts` (ux U38: the mission-wide banner) and the source
  of the `mission_runtime` attention item: whether the mission's runtime has applied its active
  generation. A recorded-snapshot lookup (`Cadence.Fleet.MissionControl.RuntimeStatus`), cheap and
  non-blocking; `nil` when it can't tell.

  `%{state: "not_applied" | "applied", reason, failure_message, desired_generation,
  applied_generation, since, applied_at, activated_at, change_set_id}`; `reason` is one of
  `Cadence.Fleet.MissionControl.RuntimeStatus.reasons/0` or nil.
  """

  alias Cadence.Fleet.MissionControl

  @spec status(binary(), binary()) :: map() | nil
  def status(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id),
      do: MissionControl.runtime_status(mission_id)

  @doc "What a spec mismatch failed to verify (the `mission_runtime` item's `reason_detail`)."
  @spec reason_detail(binary(), binary()) :: String.t() | nil
  def reason_detail(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id),
      do: MissionControl.runtime_status_reason(mission_id)
end
