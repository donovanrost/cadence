defmodule Cadence.History.GroupRows do
  @moduledoc """
  The command groups of a day: the daily housekeeping sweep (every spacecraft), the operators' ad-hoc
  groups (a few targets, a few commands), the weekly rollout, and on the last day the groups still
  waiting for a second GO when the history ends. Group ids are hashes of the day and slot.
  """

  alias Cadence.History.{Context, Doc, Hash, Profile}

  @doc "The groups requested on a day (before the history ends), with their targets resolved."
  @spec groups(Profile.t(), Context.t(), non_neg_integer()) :: [map()]
  def groups(%Profile{} = profile, %Context{} = ctx, day) do
    day_start = NaiveDateTime.add(ctx.anchor, day * 86_400, :second)
    crafts = length(ctx.spacecraft)
    adhoc = Profile.get(profile, ["commands", "adhoc"])
    awaiting = Profile.get(profile, ["commands", "residual", "groups_awaiting_go"])

    sweep = %{
      slot: 0,
      kind: :sweep,
      targets: Enum.to_list(0..(crafts - 1)),
      commands: [mix(profile, [:sweep, day])],
      hour: 2
    }

    adhocs =
      for slot <- 1..adhoc["groups_per_day"] do
        %{
          slot: slot,
          kind: :adhoc,
          targets: pick_targets(profile, crafts, adhoc["targets"], [day, slot]),
          commands: for(c <- 1..adhoc["commands"], do: mix(profile, [:adhoc, day, slot, c])),
          hour: 6 + slot * 3
        }
      end

    rollout =
      if rem(day, 7) == 3,
        do: [
          %{
            slot: 6,
            kind: :rollout,
            targets: Enum.to_list(0..(crafts - 1)),
            commands: ~w(NOOP RESET_COUNTERS SET_MODE),
            hour: 20
          }
        ],
        else: []

    regular =
      for group <- [sweep | adhocs] ++ rollout,
          requested_at =
            NaiveDateTime.add(
              day_start,
              group.hour * 3600 + Hash.below(profile.seed, [:group_time, day, group.slot], 3000),
              :second
            ),
          NaiveDateTime.compare(
            requested_at,
            NaiveDateTime.add(ctx.history_end, -8 * 3600, :second)
          ) == :lt do
        build(profile, ctx, group, requested_at, day, false)
      end

    # The residual open set: groups still waiting for a second GO when the history ends.
    waiting =
      if day == profile.days - 1 do
        for i <- 0..(awaiting - 1) do
          group = %{
            slot: 7 + i,
            kind: :adhoc,
            targets: pick_targets(profile, crafts, adhoc["targets"], [day, 7 + i]),
            commands: for(c <- 1..adhoc["commands"], do: mix(profile, [:adhoc, day, 7 + i, c])),
            hour: 0
          }

          build(
            profile,
            ctx,
            group,
            NaiveDateTime.add(ctx.history_end, -(30 + 60 * i) * 60, :second),
            day,
            true
          )
        end
      else
        []
      end

    regular ++ waiting
  end

  defp build(profile, ctx, group, requested_at, day, awaiting?) do
    operator = Enum.at(ctx.operators, Hash.below(profile.seed, [:operator, day, group.slot], 2))

    Map.merge(group, %{
      id: Hash.id("command_group", profile.seed, [day, group.slot]),
      day: day,
      requested_at: requested_at,
      operator: operator,
      awaiting?: awaiting?
    })
  end

  defp pick_targets(profile, crafts, count, key) do
    start = Hash.below(profile.seed, [:targets | key], crafts)
    stride = 1 + Hash.below(profile.seed, [:stride | key], max(div(crafts, count), 1))
    Enum.uniq(for i <- 0..(count - 1), do: rem(start + i * stride, crafts))
  end

  defp mix(profile, key) do
    Hash.pick(Profile.get(profile, ["commands", "mix"]), Hash.unit(profile.seed, [:mix | key]))
  end

  @doc "The command group row of a group."
  @spec row(Context.t(), map()) :: map()
  def row(ctx, group) do
    targets =
      for {i, index} <- Enum.with_index(group.targets),
          do: target(Enum.at(ctx.spacecraft, i), index)

    commands =
      for {name, position} <- Enum.with_index(Enum.uniq(group.commands)),
          do: command(ctx.commands[name], position)

    at = group.requested_at
    decided = NaiveDateTime.add(at, 300, :second)

    %{
      command_group_id: group.id,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      state: if(group.awaiting?, do: "approval_pending", else: "queued"),
      title: title(group),
      log_entry: nil,
      requested_by_document: Doc.wrap(actor(group.operator)),
      requested_at: at,
      requested_approver_user_id: nil,
      operation_id: nil,
      sent_back_from: nil,
      target_query_document: Doc.wrap(%{"kind" => "explicit"}),
      targets_document: Doc.wrap(targets),
      resolved_at: at,
      commands_document: Doc.wrap(commands),
      release_document:
        Doc.wrap(%{
          "not_before" => nil,
          "expires_at" => NaiveDateTime.add(at, 86_400, :second),
          "priority" => 3
        }),
      basis_document: Doc.wrap(%{}),
      policy_document: Doc.wrap(%{"second_go_required" => true, "reasons" => []}),
      preflight_document: Doc.wrap(%{}),
      member_count: length(group.targets) * length(group.commands),
      decided_by_document:
        if(group.awaiting?, do: nil, else: Doc.wrap(actor(other(ctx, group.operator)))),
      decided_at: if(group.awaiting?, do: nil, else: decided),
      decision_document:
        if(group.awaiting?,
          do: nil,
          else: Doc.wrap(%{"kind" => "go", "excluded" => [], "note" => nil})
        ),
      inserted_at: at,
      updated_at: if(group.awaiting?, do: at, else: decided)
    }
  end

  defp title(%{kind: :sweep, day: d}), do: "Daily housekeeping sweep day #{d}"
  defp title(%{kind: :adhoc, day: d, slot: s}), do: "Operator command set #{d}.#{s}"
  defp title(%{kind: :rollout, day: d}), do: "Weekly rollout day #{d}"

  # The product's stored shapes (`Validation`, `GroupSubmission.with_arguments`): a target carries its
  # index and endpoint, a command its position, classification and argument values.
  defp target(craft, index),
    do: %{
      "index" => index,
      "source_endpoint_id" => craft["endpoint"],
      "source_endpoint_ref" => craft["endpoint"],
      "spacecraft_id" => craft["id"],
      "name" => craft["name"],
      "scid" => craft["scid"]
    }

  defp command(command, position),
    do: %{
      "command_id" => command["id"],
      "id" => command["id"],
      "name" => command["name"],
      "position" => position,
      "significance" => "routine",
      "critical" => false,
      "hazardous" => false,
      "argument_values" => %{},
      "per_target" => %{}
    }

  defp actor(operator),
    do: %{"actor_kind" => "user", "user_id" => operator["id"], "display_name" => operator["name"]}

  defp other(ctx, operator),
    do: Enum.find(ctx.operators, &(&1["id"] != operator["id"])) || operator
end
