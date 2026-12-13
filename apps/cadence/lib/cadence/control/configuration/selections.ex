defmodule Cadence.Control.Configuration.Selections do
  @moduledoc """
  D3 (#544; design §3): which revision each pinned composition runs in a generation, recorded at
  submit and selected again at apply.

  - `for_catalogs/3` maps the generation's derived catalogs to their one-layer compositions and
    `Selection.select/3`'s answer: `%{composition_id => revision_id | "not_approved" |
    "reapproval_needed"}`. A catalog revision with no composition adds nothing; the activation gate's per-revision check still applies to it.
  - `check/4` runs under the activation lock (api-ops): it holds the selected revision rows
    `FOR SHARE`, selects again, and compares with what the submit recorded. Any difference
    (a newer approval in between, the recorded revision withdrawn or unrunnable) refuses
    `{:restage_needed, entries}` and nothing is written.
  """

  alias Cadence.Control.ModelPromotion.WithdrawnPins
  alias Cadence.Management.Catalog.CompositionPins
  alias Cadence.Management.MissionModels
  alias Cadence.Management.MissionModels.CompositionProvenance
  alias Cadence.Management.MissionModels.Selection
  alias Cadence.Management.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Management.SpacecraftTypes.SpacecraftTypeStore

  @type answer :: binary()
  @type entry :: %{
          composition_id: binary(),
          recorded_revision_id: binary() | nil,
          current_revision_id: binary() | nil,
          current_reason: binary() | nil,
          catalog_revision_number: integer() | nil,
          composition_number: pos_integer() | nil
        }

  # current_reason: newer_approved | unrunnable | none_left | withdrawn | nil; U109.

  @doc "`%{composition_id => answer}` and `%{catalog_revision_id => composition_id}`."
  @spec for_catalogs(binary(), binary(), [binary() | nil], keyword()) ::
          {%{binary() => answer()}, %{binary() => binary()}}
  def for_catalogs(organization_id, mission_id, catalogs, opts \\ []) do
    pins =
      for catalog <- Enum.uniq(catalogs),
          is_binary(catalog),
          {:ok, composition} <- [
            CompositionPins.for_catalog_revision(organization_id, mission_id, catalog)
          ],
          into: %{},
          do: {catalog, composition}

    selected =
      pins
      |> Map.values()
      |> Enum.uniq()
      |> Map.new(&{&1, answer(Selection.select(organization_id, mission_id, &1, opts))})

    {selected, pins}
  end

  @doc "Every catalog revision a profile or a catalog override in the mission pins (two queries)."
  @spec pinned_catalogs(binary(), binary()) :: [binary()]
  def pinned_catalogs(organization_id, mission_id) do
    SpacecraftTypeStore.pinned_catalog_revision_ids(organization_id, mission_id) ++
      Overrides.text_values_at(organization_id, mission_id, "catalog_revision_id")
  end

  defp answer({:ok, revision_id}), do: revision_id
  defp answer({:error, reason}), do: Atom.to_string(reason)

  @doc """
  Under the activation lock: `{:ok, {selected, pins}}` when what's selected now equals `recorded`,
  else `{:error, {:restage_needed, [entry()]}}`. `opts` passes `Selection.select/4`'s test-only `:runnable`.
  """
  @spec check(binary(), binary(), map() | nil, [binary() | nil], keyword()) ::
          {:ok, {map(), map()}} | {:error, {:restage_needed, [entry()]}}
  def check(organization_id, mission_id, recorded, catalogs, opts \\ []) do
    {first, _pins} = for_catalogs(organization_id, mission_id, catalogs, opts)
    :ok = MissionModels.share_lock_revisions(organization_id, mission_id, revisions(first))
    {current, pins} = for_catalogs(organization_id, mission_id, catalogs, opts)

    # commanding (#767, #546): only `first`'s revisions are locked. If a decision moved the
    # selection between the two reads, what's selected now isn't held, so it's refused too.
    against = if current == first, do: recorded || %{}, else: first

    case differences(organization_id, mission_id, against, current, opts) ++
           unselectable(organization_id, mission_id, current) do
      [] -> {:ok, {current, pins}}
      entries -> {:error, {:restage_needed, Enum.uniq_by(entries, & &1.composition_id)}}
    end
  end

  defp differences(organization_id, mission_id, recorded, current, opts) do
    for composition <- Enum.sort(Map.keys(current)),
        Map.get(recorded, composition) != Map.get(current, composition) do
      was = revision(Map.get(recorded, composition))
      now = revision(Map.get(current, composition))
      ranked = Selection.ranked(organization_id, mission_id, composition, opts)

      why = reason(was, now, ranked)

      %{
        composition_id: composition,
        recorded_revision_id: was,
        current_revision_id: now,
        current_reason: why
      }
      |> Map.merge(numbers(organization_id, mission_id, composition))
      |> put_decision(organization_id, mission_id, composition, why)
    end
  end

  # commanding's review of E2a (#546): a pinned composition whose approval was withdrawn refuses,
  # even when the submit recorded the same answer. There's no fallback to the catalog's own
  # revision, which would put an unchanged pin back on the withdrawn revision. A model nobody
  # approved that already runs stays grandfathered, as the gate's own rule (`not_approved` isn't
  # refused here).
  defp unselectable(organization_id, mission_id, current) do
    for {composition, "withdrawn"} <- Enum.sort(current) do
      %{
        composition_id: composition,
        recorded_revision_id: nil,
        current_revision_id: nil,
        current_reason: "withdrawn"
      }
      |> Map.merge(numbers(organization_id, mission_id, composition))
      |> put_decision(organization_id, mission_id, composition, "withdrawn")
    end
  end

  # U109 (E2, #546): restage_needed names the withdrawal record in `decision`.
  defp put_decision(entry, organization_id, mission_id, composition, "withdrawn"),
    do:
      Map.put(
        entry,
        :decision,
        WithdrawnPins.composition_decision(organization_id, mission_id, composition)
      )

  defp put_decision(entry, _organization_id, _mission_id, _composition, _reason), do: entry

  # What the words name the pin by (U109): its catalog revision's number while it's one layer,
  # else the composition's display number. Display only.
  defp numbers(organization_id, mission_id, composition) do
    catalog = CompositionPins.catalog_revision_for(organization_id, mission_id, composition)

    %{
      catalog_revision_number:
        CompositionPins.catalog_number(organization_id, mission_id, catalog),
      composition_number: CompositionProvenance.number(organization_id, mission_id, composition)
    }
  end

  # U109's five whys (mms-ux, #633), one to one. E2 (#546): "withdrawn" when the recorded
  # revision's approval was taken back, whether nothing is left or an older approval now runs.
  defp reason(was, now, ranked) do
    cond do
      Enum.any?(ranked, &(&1.revision_id == was and &1.status == "withdrawn")) -> "withdrawn"
      is_nil(now) -> "none_left"
      true -> moved(was, now, ranked)
    end
  end

  defp moved(was, now, ranked) do
    ids = Enum.map(ranked, & &1.revision_id)

    cond do
      Enum.any?(ranked, &(&1.revision_id == was and not &1.runnable)) -> "unrunnable"
      ahead?(ids, now, was) -> "newer_approved"
      true -> nil
    end
  end

  # `now` ranks ahead of `was` (ranked/3 is newest first); a `was` no longer linked counts behind.
  defp ahead?(ids, now, was) do
    case {Enum.find_index(ids, &(&1 == now)), Enum.find_index(ids, &(&1 == was))} do
      {nil, _was} -> false
      {_now, nil} -> true
      {now_at, was_at} -> now_at < was_at
    end
  end

  @reasons ["not_approved", "reapproval_needed", "withdrawn"]

  @doc "The revision id in a selection answer, or nil for a reason none is selectable."
  @spec revision_of(answer() | nil) :: binary() | nil
  def revision_of(answer) when answer in @reasons, do: nil
  def revision_of(answer), do: answer

  defp revision(answer), do: revision_of(answer)

  defp revisions(selected),
    do: selected |> Map.values() |> Enum.map(&revision/1) |> Enum.reject(&is_nil/1)
end
