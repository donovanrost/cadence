defmodule Cadence.Commanding.Queue.Groups.ExpiryAcknowledgement do
  @moduledoc """
  The write half of the `expired_group` attention source (ux U75, DECISIONS #97): marking a
  group's `expired` timeline event as seen. Seen is recorded on that event's payload (`seen_at`,
  `seen_by`), so the group's log gets no extra line. The items, counts and the resolved list are
  `Cadence.Commanding.ExpiredGroupAttention`, which reads the events through `events/2` and answers
  the operator with the item built from what `acknowledge/3` returns.
  """

  import Ecto.Query

  alias Cadence.Commanding.Queue.Groups.CommandGroupEventRow
  alias Cadence.Platform.Audited
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @window_s 7 * 86_400

  @doc "The group `expired` events of the last 7 days, oldest first."
  @spec events(binary(), binary()) :: [CommandGroupEventRow.t()]
  def events(org, mission) do
    since = DateTime.add(DateTime.utc_now(), -@window_s, :second)

    from(e in CommandGroupEventRow,
      where:
        e.organization_id == ^org and e.mission_id == ^mission and e.kind == "expired" and
          e.at >= ^since,
      order_by: [asc: e.at]
    )
    |> Repo.all()
  end

  @doc """
  Marks an expired group as seen and returns the event as it was, who marked it and when.
  Anything not open is `{:error, :attention_item_not_found}`.
  """
  @spec acknowledge(Scope.t(), binary(), binary()) ::
          {:ok, %{event: CommandGroupEventRow.t(), actor: map(), at: DateTime.t()}}
          | {:error, term()}
  def acknowledge(%Scope{} = scope, mission, group_id) do
    org = scope.organization_id
    now = DateTime.utc_now()

    with {:ok, actor} <- actor(scope, mission),
         %CommandGroupEventRow{} = event <- open_event(org, mission, group_id),
         seen =
           Map.merge(payload(event), %{"seen_at" => DateTime.to_iso8601(now), "seen_by" => actor}),
         {:ok, _row} <-
           event
           |> Ecto.Changeset.change(payload_document: JsonDocument.wrap_value(seen))
           |> Repo.update() do
      ScopedReadUpdates.publish(:attention_changed, org, mission)
      Audited.publish(org, "commanding", mission)
      {:ok, %{event: event, actor: actor, at: now}}
    else
      {:error, reason} -> {:error, reason}
      _not_open -> {:error, :attention_item_not_found}
    end
  end

  defp open_event(org, mission, group_id) do
    org
    |> events(mission)
    |> Enum.find(&(&1.command_group_id == group_id and not seen?(&1)))
  end

  defp seen?(event), do: Map.has_key?(payload(event), "seen_at")

  defp payload(event), do: JsonDocument.unwrap_value(event.payload_document || %{}) || %{}

  # todo(authz): Cedar should decide who may mark an expired group as seen (any operator today).
  defp actor(%Scope{user: %{user_id: id, display_name: name}} = scope, mission) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         do: {:ok, %{"kind" => "user", "id" => id, "name" => name}}
  end

  defp actor(%Scope{}, _mission), do: {:error, :forbidden}
end
