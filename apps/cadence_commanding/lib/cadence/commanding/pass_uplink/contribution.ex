defmodule Cadence.Commanding.PassUplink.Contribution do
  @moduledoc """
  What Commanding adds to a pass (`Cadence.Contacts.PassContributions.Contracts.PassContribution`):

    * `:list`: `uplink_readiness` on every pass, with the group counts of the blocked passes taken
      from the request's `uplink_blocked` attention items;
    * `:detail`: `queued_command_groups` (the groups that would lose this pass) and
      `queued_commands` (the spacecraft's queued requests);
    * on an attention item: `uplink`, the blocked-uplink block of an `uplink_blocked` item, else nil.
  """

  @behaviour Cadence.Contacts.PassContributions.Contracts.PassContribution

  alias Cadence.Commanding.PassUplink
  alias Cadence.Commanding.PassUplink.QueuedCommands

  @impl true
  def decorate(request, passes, :list) do
    blocked =
      for %{source: "uplink_blocked"} = item <- Map.get(request, :attention, []),
          into: %{},
          do: {item.pass_refs.scheduled_contact_id, item.fields.item}

    request.organization_id
    |> PassUplink.put_readiness(request.mission_id, passes, blocked)
    |> Map.new(&{&1.id, %{uplink_readiness: &1.uplink_readiness}})
  end

  def decorate(request, passes, :detail) do
    Map.new(passes, fn pass ->
      {pass.id,
       %{
         queued_command_groups:
           PassUplink.queued_for_pass(request.organization_id, request.mission_id, pass),
         queued_commands:
           QueuedCommands.queued(request.organization_id, request.mission_id, pass, request.now)
       }}
    end)
  end

  @impl true
  def attention_fields(%{source: "uplink_blocked"} = item) do
    %{
      uplink: %{
        state: "blocked",
        reason: PassUplink.reason_key(item.reason),
        since: item.raised_at,
        command_group_ids: Map.get(item, :command_group_ids, []),
        command_group_count: Map.get(item, :command_group_count, 0)
      }
    }
  end

  def attention_fields(_item), do: %{uplink: nil}
end
