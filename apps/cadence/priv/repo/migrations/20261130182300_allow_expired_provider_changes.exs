defmodule Cadence.Repo.Migrations.AllowExpiredProviderChanges do
  use Ecto.Migration

  @states ~w(observed pending_approval policy_accepted approved rejected acknowledgment_required
    acknowledged configuration_failure superseded apply_failed)
  @constraint :provider_reservation_changes_state_check

  def up, do: replace_constraint(@states ++ ["expired_undecided"])
  def down, do: replace_constraint(@states)

  defp replace_constraint(states) do
    allowed = Enum.map_join(states, ", ", &"'#{&1}'")
    drop constraint(:provider_reservation_changes, @constraint)
    create constraint(:provider_reservation_changes, @constraint, check: "lifecycle_state IN (#{allowed})")
  end
end
