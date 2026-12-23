defmodule Cadence.History.AlarmRows do
  @moduledoc """
  Limit transitions and alarm episodes, derived from a flown pass.

  A pass with a draw below `alarms.limit_transitions_per_craft_pass` has one excursion on a point that
  has limits: a violating sample inside the pass and the return to green a minute or two later. Every
  `alarms.passes_per_episode`-th excursion opens an alarm episode (raised, cleared, usually
  acknowledged by an operator); the profile's `residual.open_alarms` newest ones stay open.

  `samples/…` names the telemetry samples the rows point at, so the observation writer can store the
  samples the evidence refers to (invariant 5).
  """

  alias Cadence.History.{Context, Doc, Hash, Profile}

  @limited %{
    "HK.cmd_reject_count" => {5, 20},
    "HK.error_count" => {10, 50}
  }

  @doc "The excursion of a pass, or nil."
  @spec excursion(Profile.t(), Context.t(), map()) :: map() | nil
  def excursion(%Profile{} = profile, %Context{} = ctx, pass) do
    rate = Profile.get(profile, ["alarms", "limit_transitions_per_craft_pass"])
    points = Enum.filter(ctx.points, &Map.has_key?(@limited, &1["id"]))

    if pass.actual_aos != nil and points != [] and
         Hash.unit(profile.seed, [:excursion, pass.key]) < rate do
      point = Enum.at(points, Hash.below(profile.seed, [:alarm_point, pass.key], length(points)))
      {yellow, red} = Map.fetch!(@limited, point["id"])
      red? = Hash.unit(profile.seed, [:red, pass.key]) < 0.3
      span = NaiveDateTime.diff(pass.actual_los, pass.actual_aos)

      start =
        NaiveDateTime.add(
          pass.actual_aos,
          30 + Hash.below(profile.seed, [:alarm_at, pass.key], max(div(span, 2) - 30, 1)),
          :second
        )

      %{
        pass: pass,
        point: point,
        state: if(red?, do: "red_high", else: "yellow_high"),
        value:
          if(red?, do: red + 1 + Hash.below(profile.seed, [:v, pass.key], 5), else: yellow + 1),
        green_value: Hash.below(profile.seed, [:g, pass.key], yellow),
        violates_at: start,
        returns_at:
          NaiveDateTime.add(start, 60 + Hash.below(profile.seed, [:ret, pass.key], 60), :second),
        episode?:
          Hash.unit(profile.seed, [:episode, pass.key]) <
            1 / (Profile.get(profile, ["alarms", "passes_per_episode"]) * rate)
      }
    end
  end

  @doc "The sample id a limit event or episode points at (matches the observation writer's ids)."
  @spec sample_id(Profile.t(), map(), :violation | :return) :: binary()
  def sample_id(%Profile{seed: seed}, excursion, which),
    do: Hash.id("sample", seed, [excursion.pass.key, excursion.point["id"], which])

  @doc "Rows of one excursion keyed by table. `open?` leaves the episode open (the residual set)."
  @spec rows(Profile.t(), Context.t(), map(), boolean()) :: %{binary() => [map()]}
  def rows(%Profile{} = profile, %Context{} = ctx, excursion, open?) do
    craft = Enum.at(ctx.spacecraft, excursion.pass.craft)

    events = [
      limit_event(profile, ctx, craft, excursion, :violation),
      limit_event(profile, ctx, craft, excursion, :return)
    ]

    {episodes, episode_events} =
      if excursion.episode?, do: episode(profile, ctx, craft, excursion, open?), else: {[], []}

    %{
      "telemetry.telemetry_limit_events" => events,
      "telemetry.alarm_episodes" => episodes,
      "telemetry.alarm_episode_events" => episode_events
    }
  end

  defp limit_event(profile, ctx, craft, ex, which) do
    violation? = which == :violation
    at = if violation?, do: ex.violates_at, else: ex.returns_at
    state = if violation?, do: ex.state, else: "green"
    value = if violation?, do: ex.value, else: ex.green_value
    receipt = NaiveDateTime.add(at, 2, :second)

    %{
      limit_event_id: Hash.id("limit_event", profile.seed, [ex.pass.key, ex.point["id"], which]),
      mission_id: ctx.mission_id,
      spacecraft_id: craft["id"],
      point_id: ex.point["id"],
      point_name: ex.point["id"],
      source_sample_type: "telemetry_sample",
      sample_id: sample_id(profile, ex, which),
      limit_definition_id: Hash.id("limit_definition", profile.seed, [ex.point["id"]]),
      limit_definition_version: 1,
      limit_set_name: "default",
      evaluated_value: Doc.wrap(value),
      limit_state: state,
      normalized_state: normalize(state),
      violation: violation?,
      generation_time: at,
      receipt_time: receipt,
      provenance: %{"aged" => true},
      inserted_at: receipt,
      organization_id: ctx.organization_id
    }
  end

  # The stored actor document is plain (not wrapped): kind, id, name.
  defp actor(person), do: %{"kind" => "user", "id" => person["id"], "name" => person["name"]}

  defp normalize("red_high"), do: "red"
  defp normalize("yellow_high"), do: "yellow"
  defp normalize(_green), do: "green"

  defp episode(profile, ctx, craft, ex, open?) do
    f = episode_facts(profile, ctx, ex, open?)
    {[episode_row(ctx, craft, ex, f)], episode_events(profile, ex, f, ctx)}
  end

  # What an episode's story decides: who acknowledged it, when, and how it ended.
  defp episode_facts(profile, ctx, ex, open?) do
    id = Hash.id("alarm_episode", profile.seed, [ex.pass.key, ex.point["id"]])

    operator =
      Enum.at(ctx.operators, Hash.below(profile.seed, [:ack_by, id], length(ctx.operators)))

    rate = Profile.get(profile, ["alarms", "acknowledged"])
    cleared = if open?, do: nil, else: ex.returns_at

    %{
      id: id,
      profile: profile,
      open?: open?,
      severity: if(ex.state == "red_high", do: "critical", else: "caution"),
      ack?: not open? and Hash.unit(profile.seed, [:ack, id]) < rate,
      operator: operator,
      ack_at:
        NaiveDateTime.add(
          ex.returns_at,
          600 + Hash.below(profile.seed, [:ack_t, id], 3000),
          :second
        ),
      cleared: cleared,
      last_at: cleared || ex.violates_at
    }
  end

  defp episode_row(ctx, craft, ex, f) do
    %{
      episode_id: f.id,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      spacecraft_id: craft["id"],
      spacecraft_scope_id: craft["id"],
      source: "ground_limit",
      subject_key: "#{craft["id"]}:#{ex.point["id"]}",
      parameter_ref: ex.point["id"],
      point_name: ex.point["id"],
      context: %{"aged" => true},
      severity: f.severity,
      peak_severity: f.severity,
      source_state: ex.state,
      state: if(f.open?, do: "active", else: "cleared"),
      opened_at: ex.violates_at,
      opened_by_ref: sample_id(f.profile, ex, :violation),
      first_value: Doc.wrap(ex.value),
      last_value: Doc.wrap(if(f.open?, do: ex.value, else: ex.green_value)),
      last_observed_at: f.last_at,
      last_evaluated_at: f.last_at,
      cleared_at: f.cleared,
      cleared_by_ref: if(f.open?, do: nil, else: sample_id(f.profile, ex, :return)),
      cleared_unacknowledged: not f.open? and not f.ack?,
      acknowledged_at: if(f.ack?, do: f.ack_at),
      acknowledged_by: if(f.ack?, do: actor(f.operator)),
      assignee: nil,
      assigned_at: nil,
      inserted_at: ex.violates_at,
      updated_at: if(f.ack?, do: f.ack_at, else: f.last_at)
    }
  end

  defp episode_events(profile, ex, f, ctx) do
    steps =
      [{"raised", ex.violates_at, nil}] ++
        if(f.open?, do: [], else: [{"cleared", ex.returns_at, nil}]) ++
        if(f.ack?, do: [{"acknowledged", f.ack_at, f.operator}], else: [])

    for {kind, at, person} <- steps do
      %{
        event_id: Hash.id("alarm_episode_event", profile.seed, [f.id, kind]),
        episode_id: f.id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        kind: kind,
        actor: if(person, do: actor(person)),
        at: at,
        source_ref: nil,
        payload: %{"aged" => true}
      }
    end
  end
end
