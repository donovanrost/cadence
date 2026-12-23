defmodule Cadence.Commanding.Queue.ActivationParticipant do
  @moduledoc """
  Commanding's part in a configuration apply (ADR-026 S1,
  `Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant`). A catalog change (#65) or
  commanding turned off (L22) on a spacecraft concerns the commands on its source endpoints:

  - `assess/3` in `:preview` words the HOLDs (`catalog_cancels_commands`,
    `catalog_command_in_flight`, `commanding_command_in_flight`,
    `commanding_disabled_cancels_commands`); in `:apply` it refuses the apply while a command is
    releasing or radiating (`{:catalog_command_in_flight, ids}`, then
    `{:commanding_command_in_flight, ids}`);
  - `on_apply(:before_activation)` cancels the commands not yet released, inside the apply's
    transaction: the catalog-changed spacecraft first (`"catalog_changed"`), then the rest of those
    turning commanding off (`"commanding_disabled"`). It outputs `%{canceled_request_ids: [id]}`;
  - `after_activation(:announced)` announces what was canceled (`:commanding_changed`) and settles
    the command groups of the canceled requests, once the revision has committed.

  - `uses/4` for a mission model revision says which armed command groups still wait for their
    contact on a craft that runs it (`waiting_groups`, `GoUnreleased`), for a withdrawn approval.
  - `uses/4` for a spacecraft says whether a command was ever requested on its source endpoints
    (`commanded`) and how many wait to release (`waiting_requests`), for the archive HOLDs.

  Fleet reads the running entries and names the spacecraft in the delta; this module reads only
  commanding's own tables.
  """

  @behaviour Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant

  alias Cadence.Commanding.Queue.Cancellation
  alias Cadence.Commanding.Queue.GoUnreleased
  alias Cadence.Commanding.Queue.Groups.Timeline
  alias Cadence.Commanding.Queue.RequestActivity
  alias Cadence.Fleet.ActivationParticipants.Contracts.FleetDelta
  alias Cadence.Fleet.Directory
  alias Cadence.Platform.Audited
  alias Cadence.Platform.ScopedReadUpdates

  @impl true
  def key, do: :commanding

  @impl true
  def config_kinds, do: []

  @impl true
  def assess(org, mission, %FleetDelta{mode: :preview} = delta) do
    %{
      holds: catalog_holds(org, mission, delta) ++ switch_holds(org, mission, delta),
      refusals: []
    }
  end

  def assess(org, mission, %FleetDelta{mode: :apply} = delta) do
    refusal =
      case in_flight(org, mission, FleetDelta.with_reason(delta, :catalog_changed)) do
        [] ->
          refusal(
            in_flight(org, mission, FleetDelta.with_reason(delta, :commanding_off)),
            :commanding_command_in_flight
          )

        requests ->
          refusal(requests, :catalog_command_in_flight)
      end

    %{holds: [], refusals: refusal}
  end

  # #65: a spacecraft releasing or radiating a command right now keeps its catalog until that
  # finishes (the preview shows it as a blocking HOLD; this guards the race).
  defp refusal([], _reason), do: []
  defp refusal(requests, reason), do: [{reason, Enum.map(requests, & &1.command_request_id)}]

  defp in_flight(org, mission, changes) do
    RequestActivity.in_flight(org, mission, endpoints(changes))
  end

  @impl true
  def on_apply(:before_activation, org, mission, %FleetDelta{} = delta, %{set: set}) do
    catalog = FleetDelta.with_reason(delta, :catalog_changed)
    switched = FleetDelta.with_reason(delta, :commanding_off) -- catalog

    {:ok, by_catalog} = cancel_waiting(org, mission, set, catalog, "catalog_changed")
    {:ok, by_switch} = cancel_waiting(org, mission, set, switched, "commanding_disabled")
    {:ok, %{canceled_request_ids: by_catalog ++ by_switch}}
  end

  def on_apply(_stage, _org, _mission, _delta, _ctx), do: :ok

  # #65: commands not yet released on a spacecraft whose catalog changes are canceled with the
  # apply, so they don't fail closed at release (mid-pass) or trip stop-on-failure.
  defp cancel_waiting(_org, _mission, _set, [], _reason), do: {:ok, []}

  defp cancel_waiting(org, mission, set, changes, reason) do
    waiting =
      org
      |> RequestActivity.waiting(mission, endpoints(changes))
      |> Enum.map(& &1.command_request_id)

    outcome =
      Cancellation.cancel(
        org,
        mission,
        waiting,
        reason <> ": " <> set.change_set_id,
        %{"actor_kind" => "system", "id" => "change_set:" <> set.change_set_id}
      )

    {:ok, outcome.canceled}
  end

  @impl true
  def after_activation(
        org,
        mission,
        %{stage: :announced, outputs: %{commanding: %{canceled_request_ids: [_ | _] = ids}}}
      ) do
    # The canceled requests name their groups: one read, shared by the announcement and the settle.
    group_ids = Timeline.group_ids_of(org, mission, ids)

    ScopedReadUpdates.publish(
      :commanding_changed,
      org,
      mission,
      ScopedReadUpdates.scopes_of(group_ids)
    )

    Audited.publish(org, "commanding", mission)

    Timeline.settle_groups(org, mission, group_ids)
  end

  def after_activation(_org, _mission, _applied), do: :ok

  @impl true
  def uses(_org, _mission, {:spacecraft, []}, _opts), do: %{}

  def uses(org, mission, {:spacecraft, ids}, _opts) do
    by_spacecraft =
      org
      |> Directory.source_endpoints_by_spacecraft(mission, ids)
      |> Map.new(fn {id, refs} -> {id, Enum.map(refs, & &1.id)} end)

    all = by_spacecraft |> Map.values() |> List.flatten()
    commanded = RequestActivity.endpoints_with_requests(org, mission, all)
    waiting = RequestActivity.waiting_counts(org, mission, all)

    Map.new(ids, fn id ->
      refs = Map.get(by_spacecraft, id, [])

      {id,
       %{
         commanded: Enum.any?(refs, &MapSet.member?(commanded, &1)),
         waiting_requests: refs |> Enum.map(&Map.get(waiting, &1, 0)) |> Enum.sum()
       }}
    end)
  end

  def uses(org, mission, {:revision, ids}, opts) do
    Map.new(ids, fn id ->
      {id, %{waiting_groups: GoUnreleased.read(org, mission, id, Keyword.take(opts, [:limit]))}}
    end)
  end

  def uses(_org, _mission, _subject, _opts), do: %{}

  defp endpoints(changes), do: Enum.flat_map(changes, & &1.source_endpoint_ids)

  ## HOLDs (ux's sentences)

  defp catalog_holds(org, mission, delta) do
    case FleetDelta.with_reason(delta, :catalog_changed) do
      [] ->
        []

      changes ->
        endpoints = endpoints(changes)

        waiting_items(RequestActivity.waiting(org, mission, endpoints)) ++
          in_flight_items(RequestActivity.in_flight(org, mission, endpoints))
    end
  end

  defp waiting_items([]), do: []

  defp waiting_items(requests) do
    [
      catalog_item(:catalog_cancels_commands, false, %{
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
      catalog_item(:catalog_command_in_flight, true, %{
        requests: requests,
        sentence:
          "#{plural(length(requests), "command")} on these spacecraft #{verb(requests)} " <>
            "releasing or radiating now. Apply when #{if length(requests) == 1, do: "it", else: "they"} finish."
      })
    ]
  end

  defp catalog_item(reason, blocking, extra),
    do: item(reason, nil, [], blocking, extra)

  defp switch_holds(org, mission, delta) do
    delta
    |> FleetDelta.with_reason(:commanding_off)
    |> Enum.flat_map(&commanding_items(org, mission, &1))
  end

  defp commanding_items(org, mission, change) do
    %{spacecraft_id: id, display_name: name, source_endpoint_ids: endpoints} = change
    waiting = RequestActivity.waiting(org, mission, endpoints)
    in_flight = RequestActivity.in_flight(org, mission, endpoints)

    sending =
      for request <- in_flight do
        item(:commanding_command_in_flight, id, [id], true, %{
          requests: [request],
          sentence:
            "Commanding can't be turned off for #{name} while “#{request.command_name}” is " <>
              "being sent to it. Abort that request or wait for it to finish."
        })
      end

    canceled =
      if waiting == [],
        do: [],
        else: [
          item(:commanding_disabled_cancels_commands, id, [id], false, %{
            requests: waiting,
            sentence:
              "Turning commanding off cancels #{commands(length(waiting))} to be sent to " <>
                "#{name} when this is applied."
          })
        ]

    sending ++ canceled
  end

  defp item(reason, entity_id, spacecraft_ids, blocking, extra) do
    Map.merge(
      %{
        op_id: nil,
        change_id: nil,
        kind: "spacecraft",
        entity_id: entity_id,
        reason: reason,
        spacecraft_ids: spacecraft_ids,
        blocking: blocking
      },
      extra
    )
  end

  defp commands(1), do: "1 command waiting"
  defp commands(n), do: "#{n} commands waiting"

  defp plural(1, word), do: "1 #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  defp verb([_one]), do: "is"
  defp verb(_many), do: "are"
end
