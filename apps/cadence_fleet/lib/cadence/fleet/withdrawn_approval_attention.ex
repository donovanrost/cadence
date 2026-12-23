defmodule Cadence.Fleet.WithdrawnApprovalAttention do
  @moduledoc """
  The `model_approval_withdrawn` source of the mission attention read (E2, #546; U109): a craft
  whose active generation runs a revision whose approval was withdrawn. One item per craft, id
  `<revision_id>:<spacecraft_id>`, high severity, its facts nested in `withdrawal` (console's
  `now/withdrawnComposition.ts`):
  `{revision_id, catalog_revision, kind, decided_by, decided_at, reason, composition,
  earlier_approved}`.

  It comes from the same read as the craft's state line and commanding's HOLD
  (`Fleet.ModelPromotion.WithdrawnPins`), so they always agree. Derived on every read: there's nothing to
  acknowledge, and the item leaves when the craft runs an approved revision. `earlier_approved`
  is what the next staging would select (the way out), or nil when nothing approved is left.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Fleet.MissionModelApprovals.CompositionKeys
  alias Cadence.Fleet.ModelPromotion
  alias Cadence.Models.Catalog

  @source "model_approval_withdrawn"
  # The item's own keys on the wire `attention` object (console's now/withdrawnComposition.ts).
  @wire_keys [:spacecraft_id, :severity, :withdrawal]

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def wire_keys, do: @wire_keys

  @impl true
  def issues(%Query{} = query),
    do: Issues.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @doc "Open items, one per affected craft."
  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    case withdrawn(org, mission) do
      {_affected, pins} when map_size(pins) == 0 ->
        []

      {affected, pins} ->
        revisions = Map.keys(affected)
        compositions = CompositionKeys.for_list(org, mission, revisions)
        catalogs = Catalog.catalogs_of_model_revisions(org, mission, revisions)

        for {spacecraft_id, pin} <- Enum.sort(pins) do
          item(spacecraft_id, pin, compositions, catalogs)
        end
    end
  end

  # The revisions withdrawn and the craft pinned to them: what makes an item, and all a count needs.
  defp withdrawn(org, mission) do
    affected = ModelPromotion.withdrawn_affected(org, mission)

    case affected |> Map.values() |> List.flatten() do
      [] -> {affected, %{}}
      craft -> {affected, ModelPromotion.withdrawn_pins(org, mission, craft)}
    end
  end

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(_org, _mission, _since), do: []

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission) do
    {_affected, pins} = withdrawn(org, mission)
    %{open: map_size(pins), acknowledged: 0}
  end

  defp item(spacecraft_id, pin, compositions, catalogs) do
    decision = pin.decision

    %{
      id: "#{pin.revision_id}:#{spacecraft_id}",
      source: @source,
      state: "open",
      severity: "crit",
      spacecraft_id: spacecraft_id,
      raised_at: decision.at,
      since: decision.at,
      acknowledged_by: nil,
      resolution: nil,
      withdrawal: %{
        revision_id: pin.revision_id,
        catalog_revision: Map.get(catalogs, pin.revision_id),
        kind: decision.kind,
        decided_by: decision.by,
        decided_at: decision.at,
        reason: decision.reason,
        composition: Map.get(compositions, pin.revision_id),
        # The way out, from the same read as the state line (WithdrawnPins).
        earlier_approved: pin.earlier_approved
      }
    }
  end
end
