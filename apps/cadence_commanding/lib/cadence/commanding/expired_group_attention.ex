defmodule Cadence.Commanding.ExpiredGroupAttention do
  @moduledoc """
  The `expired_group` source of the mission attention read (ux U75, DECISIONS #97): a command group
  whose deadline passed before all its members went out. One item per group (`id` = the group
  id), from its `expired` timeline event (`Groups.ExpiryEvent`), for 7 days or until an operator
  marks it as seen (`acknowledge/3`, written by `CommandGroups.acknowledge_expired/3`). Seen is
  recorded on that event's payload (`seen_at`, `seen_by`), so the group's log gets no extra line.

  P2. The queue row is `caution` when part of the group went out (`sent > 0`), `info` when none
  did. Keys: `group {id, title}`, `spacecraft_id` (the target when the group has one, else nil),
  `target_count`, `sent`, `total`, `expired_at`, `actions: ["acknowledge"]`.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.Action
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Commanding.CommandGroups, as: ControlCommandGroups
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Platform.JsonDocument

  @source "expired_group"

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :acknowledge}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def outcome(:acknowledge, %Query{} = query, _before, %{event: event, actor: actor, at: at}) do
    with {:ok, item} <-
           resolved_item(query.organization_id, query.mission_id, event, actor, at),
         do: {:ok, AttentionIssue.present(__MODULE__, item, query)}
  end

  # U75: caution when part of the group went out, info when none did.
  def rank(item, _now) do
    {2, if(Map.get(item, :severity) == "info", do: :info, else: :caution),
     Map.get(item, :starts_at)}
  end

  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    open = org |> events(mission) |> Enum.reject(&seen?/1)
    groups = ControlCommandGroups.fetch_many(org, mission, Enum.map(open, & &1.command_group_id))
    Enum.flat_map(open, &item(Map.fetch(groups, &1.command_group_id), &1))
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission),
    do: %{open: org |> events(mission) |> Enum.reject(&seen?/1) |> length(), acknowledged: 0}

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    for event <- events(org, mission),
        payload = payload(event),
        at = timestamp(payload["seen_at"]),
        at != nil and DateTime.compare(at, since) != :lt do
      %{
        id: event.command_group_id,
        source: @source,
        resolved_by: payload["seen_by"],
        action: "acknowledged",
        resolved_at: at
      }
    end
  end

  @doc """
  The resolved item of an expired group an operator marked as seen (control wrote it, from
  `CommandGroups.acknowledge_expired/3`). A group that vanished is `attention_item_not_found`.
  """
  @spec resolved_item(binary(), binary(), map(), map(), DateTime.t()) ::
          {:ok, map()} | {:error, :attention_item_not_found}
  def resolved_item(org, mission, event, actor, %DateTime{} = now) do
    group = ControlCommandGroups.fetch_many(org, mission, [event.command_group_id])

    case item(Map.fetch(group, event.command_group_id), event) do
      [item] ->
        {:ok,
         Map.merge(item, %{
           state: "resolved",
           acknowledged_by: actor,
           resolution: %{action: "acknowledged", actor: actor, at: now, note: nil}
         })}

      _not_open ->
        {:error, :attention_item_not_found}
    end
  end

  defp events(org, mission), do: ControlCommandGroups.expired_events(org, mission)

  defp item(found, event) do
    case found do
      {:ok, group} ->
        payload = payload(event)
        sent = payload["sent"] || 0
        targets = group.targets || []

        [
          %{
            id: group.command_group_id,
            source: @source,
            conflict: "expired",
            state: "open",
            severity: if(sent > 0, do: "caution", else: "info"),
            group: %{id: group.command_group_id, title: group.title},
            spacecraft_id: single_target(targets),
            target_count: length(targets),
            sent: sent,
            total: group.member_count,
            expired_at: event.at,
            raised_at: event.at,
            actions: ["acknowledge"],
            acknowledged_by: nil,
            resolution: nil
          }
        ]

      _gone ->
        []
    end
  end

  defp single_target([%{"spacecraft_id" => id}]), do: id
  defp single_target(_targets), do: nil

  defp seen?(event), do: Map.has_key?(payload(event), "seen_at")

  defp payload(event), do: JsonDocument.unwrap_value(event.payload_document || %{}) || %{}

  defp timestamp(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> at
      _invalid -> nil
    end
  end

  defp timestamp(_none), do: nil
end
