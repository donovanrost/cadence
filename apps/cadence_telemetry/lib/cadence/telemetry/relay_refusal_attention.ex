defmodule Cadence.Telemetry.RelayRefusalAttention do
  @moduledoc """
  The `relay_refusal` source of the mission attention read (#1211, #1078 E1b): origin craft whose
  packets a relay carried and Cadence is refusing (`relay_origin_unavailable`, #1190), grouped by
  relay and cause. It reads `Cadence.Telemetry.RelayRefusalAttention.OpenRefusals`, so a pair is open while
  its latest refusal is recent and the craft hasn't been heard since, and closes by itself when its
  packets are handed over again.

  One item per (relay endpoint, cause), id `<relay_source_endpoint_id>:<cause>`: 40 craft refused
  for one reason through one relay are one item with `spacecraft_count: 40` (a sample of at most
  #{10} in `spacecraft_ids`, named as the queue row's `spacecraft`), never 40 items. It carries
  `relay` (`{id, label}`, the endpoint the packets arrived on), `reason` (the cause key:
  `circuit_open`, `partition_not_running`, `partition_outcome_unknown`, `relay_handoff_expired`,
  `unknown`), `refusals`, `since` (the earliest refusal in the group's window), `last_refused_at`,
  `receipts` (`ok | degraded`) and `truncated` (the open refusals read hit its cap).

  Derived on every read, like `provider_ephemeris`: nothing to acknowledge, and an item leaves when
  no craft in its group is refused any more (no fade-out row). A refusal written publishes
  `:attention_changed`; a refusal closing is derived at read time (the craft's telemetry arriving).
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Platform.ReadMemo
  alias Cadence.Telemetry.RelayRefusalAttention.OpenRefusals

  @source "relay_refusal"
  # The item's own keys on the wire `attention` object.
  @wire_keys [
    :relay,
    :spacecraft_count,
    :reason,
    :refusals,
    :last_refused_at,
    :receipts,
    :truncated
  ]
  @sample 10

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def wire_keys, do: @wire_keys

  @impl true
  def issues(%Query{} = query),
    do: Issues.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @doc "Open items, one per (relay endpoint, cause) group."
  @spec items(binary(), binary()) :: [map()]
  def items(org, mission), do: org |> groups(mission) |> Enum.map(&item/1)

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(_org, _mission, _since), do: []

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission), do: %{open: org |> groups(mission) |> length(), acknowledged: 0}

  # One read of the open refusals per attention load, shared by the items and the counts.
  defp groups(org, mission) do
    {:ok, groups} =
      ReadMemo.fetch({__MODULE__, org, mission}, fn -> {:ok, build(org, mission)} end)

    groups
  end

  defp build(org, mission) do
    open = OpenRefusals.load(org, mission)

    open.refusals
    |> Enum.group_by(&{relay_id(&1), &1.cause || "unknown"})
    |> Enum.map(fn {{relay_id, cause}, refusals} -> group(relay_id, cause, refusals, open) end)
    |> Enum.sort_by(&{DateTime.to_unix(&1.last_refused_at, :microsecond) * -1, &1.id})
  end

  defp group(relay_id, cause, refusals, open) do
    %{
      id: "#{relay_id}:#{cause}",
      relay: hd(refusals).relay || %{id: relay_id, label: nil},
      cause: cause,
      spacecraft_ids:
        refusals |> Enum.map(& &1.spacecraft.id) |> Enum.sort() |> Enum.take(@sample),
      spacecraft_count: length(refusals),
      refusals: refusals |> Enum.map(& &1.refusals) |> Enum.sum(),
      since: refusals |> Enum.map(& &1.since) |> Enum.min(DateTime),
      last_refused_at: refusals |> Enum.map(& &1.last_refused_at) |> Enum.max(DateTime),
      receipts: open.receipts,
      truncated: open.truncated
    }
  end

  defp relay_id(%{relay: %{id: id}}), do: id
  defp relay_id(_refusal), do: "unknown"

  defp item(group) do
    %{
      id: group.id,
      source: @source,
      conflict: group.cause,
      state: "open",
      relay: group.relay,
      spacecraft_ids: group.spacecraft_ids,
      spacecraft_count: group.spacecraft_count,
      reason: group.cause,
      refusals: group.refusals,
      last_refused_at: group.last_refused_at,
      receipts: group.receipts,
      truncated: group.truncated,
      raised_at: group.since,
      since: group.since,
      acknowledged_by: nil,
      resolution: nil
    }
  end
end
