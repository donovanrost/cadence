defmodule Cadence.Telemetry.TelemetryReceipts do
  @moduledoc """
  When each spacecraft of a mission was last heard, and the limit facts the same read yields
  (#798). Newest receipt time per spacecraft comes from live telemetry values, the limit-state
  summary the alarm-state writers keep (`SemanticObservations.FleetAlarms`, #871) and the durable
  history store, so a spacecraft once heard is never reported as never heard after a restart.

  The durable history store (QuestDB in production) can hang. Its receipts only fill in spacecraft
  not heard since the last restart, so a slow or failed store degrades to the live values and limit
  states instead of holding the whole read. It is not asked on every read: `DurableReceiptCache`
  keeps its last answer (`durable_receipts_ttl_ms`, 60 s). A fixed number of reads however large
  the fleet is.

  Fleet status, the spacecraft directory and detail, the console runtime and the open relay
  refusals all judge "heard" by this read.
  """

  alias Cadence.Telemetry.DurableReceiptCache
  alias Cadence.Telemetry.Query
  alias Cadence.Telemetry.Semantics
  alias Cadence.Telemetry.TelemetryViews, as: TelemetryReads

  @doc """
  What the live read needs of limits and telemetry, from the database and the cache and never by
  reading every value: `{limits, received, telemetry}`, the limit conditions per spacecraft, each
  spacecraft's newest receipt and whether the durable store answered (`:ok` or `:degraded`).
  """
  @spec live(binary(), binary()) ::
          {%{binary() => map()}, %{binary() => DateTime.t()}, :ok | :degraded}
  def live(organization_id, mission_id) do
    alarms = Semantics.fleet_alarms(organization_id, mission_id)
    durable = durable(organization_id, mission_id)

    limits = Map.new(alarms, fn {id, alarm} -> {id, alarm_facts(alarm)} end)

    received =
      merge_newest([
        Map.new(alarms, fn {id, alarm} -> {id, alarm.last_received_at} end),
        TelemetryReads.last_receipts(organization_id, mission_id),
        durable.receipts
      ])

    {limits, received, durable.telemetry}
  end

  @doc """
  Newest receipt time per spacecraft id: live telemetry values, limit evaluations, and the durable
  history store.
  """
  @spec last_received_by_spacecraft(binary(), binary()) :: %{binary() => DateTime.t()}
  def last_received_by_spacecraft(organization_id, mission_id),
    do: organization_id |> last_received_with_status(mission_id) |> elem(0)

  @doc """
  `last_received_by_spacecraft/2` plus whether the durable history store answered: `:ok`, or
  `:degraded` when it timed out or failed and only live receipts are included.
  """
  @spec last_received_with_status(binary(), binary()) ::
          {%{binary() => DateTime.t()}, :ok | :degraded}
  def last_received_with_status(organization_id, mission_id) do
    {_limits, received, telemetry} = live(organization_id, mission_id)
    {received, telemetry}
  end

  @doc """
  `last_received_with_status/2` for `spacecraft_ids` only: the receipts of the craft a page shows,
  without reading the alarm summaries of the others (the live and durable receipts are the node's
  memory and the cache, so they are narrowed, not read again).
  """
  @spec last_received_for(binary(), binary(), [binary()]) ::
          {%{binary() => DateTime.t()}, :ok | :degraded}
  def last_received_for(organization_id, mission_id, spacecraft_ids) do
    durable = durable(organization_id, mission_id)

    received =
      merge_newest([
        Semantics.alarm_receipts(organization_id, mission_id, spacecraft_ids),
        organization_id
        |> TelemetryReads.last_receipts(mission_id)
        |> Map.take(spacecraft_ids),
        Map.take(durable.receipts, spacecraft_ids)
      ])

    {received, durable.telemetry}
  end

  @doc """
  How many of the mission's active spacecraft have been heard, and whether the durable history store
  answered: `{count, :ok | :degraded}`. The node's memory and the durable cache give the ids; the
  alarm summaries are an `EXISTS` inside the one counting statement, so no receipt map of the
  fleet is built.
  """
  @spec heard_count(binary(), binary()) :: {non_neg_integer(), :ok | :degraded}
  def heard_count(organization_id, mission_id) do
    durable = durable(organization_id, mission_id)

    memory_ids =
      organization_id
      |> TelemetryReads.last_receipts(mission_id)
      |> Map.keys()
      |> Kernel.++(Map.keys(durable.receipts))
      |> Enum.uniq()

    {Semantics.heard_count(organization_id, mission_id, memory_ids), durable.telemetry}
  end

  defp durable(organization_id, mission_id) do
    DurableReceiptCache.get({__MODULE__, :durable, organization_id, mission_id}, fn ->
      Query.receipts_by_spacecraft(organization_id, mission_id)
    end)
  end

  # A spacecraft's limit facts from the live catalog monitoring alarms the runtime keeps (#451 T3d;
  # the ground limits of the batch evaluations no longer count).
  defp alarm_facts(alarm) do
    %{
      limit_state: alarm.limit_state,
      violating: alarm.active,
      worst: Map.put(alarm.worst, :source, :catalog_monitoring),
      worst_evaluated_at: nil
    }
  end

  defp merge_newest(maps) do
    Enum.reduce(maps, %{}, fn map, acc ->
      Enum.reduce(map, acc, fn
        {_id, nil}, acc -> acc
        {id, at}, acc -> Map.update(acc, id, at, &newest(&1, at))
      end)
    end)
  end

  defp newest(a, b), do: Enum.max([a, b], DateTime)
end
