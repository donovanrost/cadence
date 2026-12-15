defmodule Cadence.Control.Configuration.ScidSharingView do
  @moduledoc """
  The same-SCID HOLDs (`scid_shared_in_organization`, ux U81 §1) as the viewer may see them. The
  kind raises one folded item per spacecraft that names no mission; this names a mission item for
  each other mission the viewer can open and folds the rest, so no other mission's id or name
  leaves through any other path. Which missions share a SCID comes from the ground network
  participant (`Cadence.Management.ActivationParticipants.uses/4`, `{:scid, scids}`).
  """

  alias Cadence.Management.ActivationParticipants
  alias Cadence.Management.ConfigurationAccess
  alias Cadence.Management.Spacecraft
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions.Contracts.Mission

  @doc """
  The same-SCID HOLDs of a preview (or of a submit/review refusal carrying one) as `scope` sees
  them: the kind's folded item becomes one named item per mission the viewer can open, sorted by
  name, plus one folded item counting the rest. Anything else passes through unchanged.
  """
  @spec for_viewer(term(), Scope.t(), Mission.t()) :: term()
  def for_viewer({:ok, %{checks: _} = preview}, scope, mission),
    do: {:ok, for_viewer(preview, scope, mission)}

  def for_viewer({:error, {tag, %{checks: _} = preview}}, scope, mission)
      when tag in [:holds_not_acknowledged, :holds_blocking, :checks_failed],
      do: {:error, {tag, for_viewer(preview, scope, mission)}}

  def for_viewer(%{checks: checks} = preview, %Scope{} = scope, %Mission{} = mission) do
    shared =
      case held_scids(checks) do
        [] -> %{}
        scids -> sharing(mission, scids)
      end

    %{preview | checks: Enum.map(checks, &viewer_check(&1, scope, shared))}
  end

  def for_viewer(other, _scope, _mission), do: other

  # Every SCID the folded items name, read once for all of them.
  defp held_scids(checks) do
    for %{items: items} <- checks,
        %{details: %{scid: scid}} = item <- items,
        item[:reason] == Spacecraft.scid_hold_reason(),
        uniq: true,
        do: scid
  end

  defp viewer_check(%{items: items} = check, scope, shared),
    do: %{check | items: Enum.flat_map(items, &viewer_items(&1, scope, shared))}

  defp viewer_check(check, _scope, _shared), do: check

  defp viewer_items(%{entity_id: id, details: %{scid: scid}} = item, scope, shared) do
    if item[:reason] == Spacecraft.scid_hold_reason(),
      do: split(item, id, scid, scope, Map.get(shared, scid, [])),
      else: [item]
  end

  defp viewer_items(item, _scope, _shared), do: [item]

  defp split(item, _id, _scid, _scope, []), do: [item]

  defp split(_item, id, scid, scope, shared) do
    {named, hidden} = Enum.reduce(shared, {[], []}, &by_visibility(&1, &2, scope))
    named_items(id, scid, named) ++ folded(id, scid, hidden)
  end

  defp by_visibility(other, {named, hidden}, scope) do
    case ConfigurationAccess.authorize(scope, other.mission_id, :read) do
      {:ok, %Mission{} = seen} -> {[{seen, other} | named], hidden}
      {:error, _not_visible} -> {named, [other | hidden]}
    end
  end

  defp named_items(id, scid, named) do
    named
    |> Enum.sort_by(fn {seen, _other} -> {seen.display_name, seen.mission_id} end)
    |> Enum.map(fn {seen, other} ->
      mission_ref = %{id: seen.mission_id, name: seen.display_name}
      Spacecraft.scid_hold_item(id, scid, other.provider_accounts, mission_ref, 1)
    end)
  end

  defp folded(_id, _scid, []), do: []

  defp folded(id, scid, hidden),
    do: [
      Spacecraft.scid_hold_item(
        id,
        scid,
        Enum.flat_map(hidden, & &1.provider_accounts),
        nil,
        length(hidden)
      )
    ]

  # `%{scid => [%{mission_id, provider_accounts}]}`, a SCID nobody shares left out.
  defp sharing(mission, scids) do
    mission.organization_id
    |> ActivationParticipants.uses(mission.mission_id, {:scid, scids})
    |> Map.new(fn {scid, uses} -> {scid, Map.get(uses, :shared, [])} end)
  end
end
