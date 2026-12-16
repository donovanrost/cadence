defmodule Cadence.Commanding.CommandGroups.AttentionActions do
  @moduledoc """
  The operator action behind the `expired_group` attention source (ux U75): marking an expired
  command group as seen (`Cadence.Commanding.CommandGroups.acknowledge_expired/3`). An
  `Cadence.Attention.Issues.Contracts.Actor`; the outcome is `%{event, actor, at}`.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Actor

  alias Cadence.Commanding.CommandGroups

  @impl true
  def sources, do: ["expired_group"]

  @impl true
  def act(:acknowledge, "expired_group", scope, mission, group_id, _input, _before),
    do: CommandGroups.acknowledge_expired(scope, mission, group_id)

  def act(_action, _source, _scope, _mission, _key, _input, _before),
    do: {:error, :attention_item_not_found}
end
