defmodule Cadence.Management.Spacecraft.ConfigKinds.CatalogCompatibility do
  @moduledoc """
  Derived check (DECISIONS #36/#65): a change set that moves spacecraft onto another catalog
  produces a runtime generation (telemetry decode and command models follow the new catalog).
  It holds for review:

  - `catalog_change`: which spacecraft move from which catalog to which (acknowledge);
  - `catalog_cancels_commands`: commands waiting to release on them, which the apply cancels
    (`catalog_changed`) rather than let them fail closed at release (acknowledge);
  - `catalog_command_in_flight`: a command releasing or radiating on them right now. Blocking:
    the apply waits for it to finish;
  - `catalog_configuration_pending`: a newer spacecraft configuration that isn't active yet.
    Blocking: activate or discard it first;
  - `model_approval_withdrawn` (E2, #546): touched spacecraft run a revision whose approval was
    withdrawn. Blocking, whatever else changes: move them to an approved composition first.

  Never staged. The configured generation builder decides what changes, as for framing.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Boundary.Modules
  alias Cadence.Platform.ConfigFields, as: F
  alias Cadence.Platform.ConfigurationSettings

  @impl true
  def kind, do: "catalog_compatibility"

  @impl true
  def id_prefix, do: "catalog"

  @impl true
  def load(_organization_id, _mission_id, _ids), do: %{}

  @impl true
  def normalize(_action, _id, _document), do: {:error, [F.error("", "This check isn't staged")]}

  @impl true
  def validate(_organization_id, _mission_id, _action, _entity_id, _previous, _proposed), do: :ok

  @impl true
  def write(_organization_id, _mission_id, _action, _id, _previous, _proposed, _options),
    do: {:error, :not_staged}

  @impl true
  def summary(_action, _previous, _proposed), do: "Catalog compatibility"

  @impl true
  def runtime_impact(_action, _previous, _proposed), do: :none

  @impl true
  def holds(organization_id, mission_id, entries) do
    touched =
      entries
      |> Enum.filter(&(&1.kind in ["spacecraft", "spacecraft_override"] and &1.op == :update))
      |> Enum.map(& &1.entity_id)
      |> Enum.uniq()

    with [_ | _] <- touched,
         true <- ConfigurationSettings.profile_framing_generations?(organization_id, mission_id),
         builder when builder != nil <-
           Application.get_env(:cadence_management, :configuration_generation) do
      catalog_items(builder, organization_id, mission_id, touched) ++
        withdrawn_items(builder, organization_id, mission_id, touched)
    else
      _nothing -> []
    end
  end

  defp catalog_items(builder, organization_id, mission_id, touched) do
    case builder.catalog_impact(organization_id, mission_id, touched) do
      %{changes: changes} = impact when map_size(changes) > 0 ->
        change_items(changes, Map.get(impact, :labels, %{})) ++
          waiting_items(impact.waiting) ++
          in_flight_items(impact.in_flight) ++
          pending_items(impact.pending) ++
          unapproved_items(Map.get(impact, :unapproved, []), Map.get(impact, :labels, %{}))

      _no_change ->
        []
    end
  end

  # E2 (#546; U109): craft on a revision whose approval was withdrawn can't take a new
  # configuration (the gate refuses it at apply), whatever else changes. Blocking.
  defp withdrawn_items(builder, organization_id, mission_id, touched) do
    if Modules.exports?(builder, :withdrawn_impact, 3) do
      for target <- builder.withdrawn_impact(organization_id, mission_id, touched) do
        item(:model_approval_withdrawn, target.spacecraft_ids, true, %{
          details:
            Map.take(target, [:revision_id, :composition_id, :catalog_revision_number, :decision]),
          sentence:
            "#{count(target.spacecraft_ids)} #{on(target)}, which is no longer approved, so " <>
              "it can't take a new configuration that uses it. Move it to an approved " <>
              "composition first."
        })
      end
    else
      []
    end
  end

  defp on(%{catalog_revision_number: number}) when is_integer(number),
    do: "is on catalog rev #{number}"

  defp on(_target), do: "is on a composition"

  # Revisions read "rev N" (qa: raw ids read badly); the builder names them.
  defp change_items(changes, labels) do
    label = fn id -> if id, do: Map.get(labels, id, id), else: "none" end

    changes
    |> Enum.group_by(fn {_id, change} -> {change.from, change.to} end, &elem(&1, 0))
    |> Enum.map(fn {{from, to}, ids} ->
      item(:catalog_change, ids, false, %{
        from: from,
        to: to,
        sentence:
          "#{count(ids)} will decode telemetry and build commands with catalog " <>
            "#{label.(to)} instead of #{label.(from)}."
      })
    end)
  end

  # #92 (a): a generation can't introduce a mission model nobody approved (Control.ModelApprovalGate).
  defp unapproved_items(targets, labels) do
    for target <- targets do
      label = Map.get(labels, target.catalog_revision_id, rev(target.catalog_revision_number))

      item(:mission_model_not_approved, target.spacecraft_ids, true, %{
        details:
          Map.take(target, [
            :catalog_revision_id,
            :catalog_revision_number,
            :catalog_database_id,
            :mission_model_revision_id
          ]),
        # ux U65.
        sentence:
          "Catalog #{label} isn't approved yet, so #{count(target.spacecraft_ids)} can't move " <>
            "to it. An org admin approves it in Setup › Catalog first."
      })
    end
  end

  defp rev(number) when is_integer(number), do: "rev #{number}"
  defp rev(_number), do: "revision"

  defp waiting_items([]), do: []

  defp waiting_items(requests) do
    [
      item(:catalog_cancels_commands, [], false, %{
        requests: requests,
        sentence:
          "#{plural(length(requests), "command")} waiting to release on these spacecraft " <>
            "will be canceled when this applies (catalog changed)."
      })
    ]
  end

  defp in_flight_items([]), do: []

  defp in_flight_items(requests) do
    [
      item(:catalog_command_in_flight, [], true, %{
        requests: requests,
        sentence:
          "#{plural(length(requests), "command")} on these spacecraft #{verb(requests)} " <>
            "releasing or radiating now. Apply when #{if length(requests) == 1, do: "it", else: "they"} finish."
      })
    ]
  end

  defp pending_items([]), do: []

  defp pending_items(ids) do
    [
      item(:catalog_configuration_pending, ids, true, %{
        sentence:
          "#{count(ids)} #{if length(ids) == 1, do: "has", else: "have"} a newer configuration " <>
            "that isn't active yet. Activate or discard it before the catalog moves."
      })
    ]
  end

  defp item(reason, spacecraft_ids, blocking, extra) do
    Map.merge(
      %{
        op_id: nil,
        change_id: nil,
        kind: "spacecraft",
        entity_id: List.first(spacecraft_ids),
        reason: reason,
        spacecraft_ids: spacecraft_ids,
        blocking: blocking
      },
      extra
    )
  end

  defp count([_one]), do: "1 spacecraft"
  defp count(ids), do: "#{length(ids)} spacecraft"

  defp plural(1, word), do: "1 #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  defp verb([_one]), do: "is"
  defp verb(_many), do: "are"
end
