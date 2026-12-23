defmodule Cadence.History.ConfigRows do
  @moduledoc """
  The mission's configuration history: applied change sets (with their change, ops, review, revision and
  revision entries) and the mission-model activations (request, decision, execution).

  Three kinds of events, scheduled from `configuration` in the profile over the history window:
  `change_sets` small edits (`entries_per_set` source references each, in pairs that change a source
  reference and change it back), `fleet_edits_per_week` fleet-wide edits a week (one `relay` entry per
  spacecraft, toggled so that an even count leaves the live value) and `model_revisions_per_week`
  activations a week. Revision numbers continue the seed's (`first_revision`), in time order, so a day's
  rows need no state from another day.

  The live configuration is not changed (the spacecraft rows keep their seed values); the ledger is
  history that ends in the values the seed already has.
  """

  alias Cadence.History.{Context, Doc, Hash, Profile}

  @policy %{
    "policy" => "scoped_activation_approvals_v1",
    "approval_required" => true,
    "separation_of_duties" => true,
    "required_human_approvals" => 1
  }

  @doc "Tables written, in load order."
  @spec tables() :: [binary()]
  def tables,
    do: ~w(
      fleet.mission_config_change_sets fleet.mission_config_changes fleet.mission_config_ops
      fleet.mission_config_reviews fleet.mission_config_revisions fleet.mission_config_revision_entries
      fleet.activation_requests fleet.activation_decisions fleet.activation_executions
    )

  @doc "The events of the whole window, in time order, each with its index (revision numbers follow it)."
  @spec schedule(Profile.t(), Context.t()) :: [map()]
  def schedule(%Profile{} = profile, %Context{} = ctx) do
    cfg = Profile.get(profile, ["configuration"])
    weeks = div(profile.days, 7)

    small =
      for i <- 0..(cfg["change_sets"] - 1),
          do: %{kind: :small, n: i, day: div((2 * i + 1) * profile.days, 2 * cfg["change_sets"])}

    fleet =
      for w <- 0..(weeks - 1)//1,
          n <- 0..(cfg["fleet_edits_per_week"] - 1)//1,
          do: %{kind: :fleet, n: w * cfg["fleet_edits_per_week"] + n, day: 7 * w + 1 + 3 * n}

    models =
      for w <- 0..(weeks - 1)//1,
          n <- 0..(cfg["model_revisions_per_week"] - 1)//1,
          do: %{kind: :model, n: w * cfg["model_revisions_per_week"] + n, day: 7 * w + 2 + 2 * n}

    (small ++ fleet ++ models)
    |> Enum.map(fn e ->
      hour = 9 + Hash.below(profile.seed, [:config_hour, e.kind, e.n], 8)
      minute = Hash.below(profile.seed, [:config_minute, e.kind, e.n], 60)
      at = NaiveDateTime.add(ctx.anchor, e.day * 86_400 + hour * 3600 + minute * 60, :second)
      Map.put(e, :at, at)
    end)
    |> Enum.filter(
      &(NaiveDateTime.compare(&1.at, NaiveDateTime.add(ctx.history_end, -3_600, :second)) == :lt)
    )
    |> Enum.sort_by(& &1.at, NaiveDateTime)
    |> Enum.with_index()
    |> Enum.map(fn {e, i} -> Map.put(e, :index, i) end)
    |> number_revisions(cfg["first_revision"])
  end

  # Model activations are not ledger revisions; the others take consecutive numbers after the seed's.
  defp number_revisions(events, first) do
    {numbered, _next} =
      Enum.map_reduce(events, first, fn
        %{kind: :model} = e, next -> {e, next}
        e, next -> {Map.put(e, :revision, next), next + 1}
      end)

    numbered
  end

  @doc """
  The net entity change over a revision range, the way `GET /config/compare?from=F&to=T` reads it:
  the ledger entries of revisions `F + 1..T`, folded per `{entity_id, path}` from the first `before` value
  to the last `after` value. Returns the `{entity_id, path}` pairs whose two ends differ, so an apply and
  its revert net to nothing.
  """
  @spec net_change([map()], Profile.t(), Context.t(), non_neg_integer(), non_neg_integer()) :: [
          {binary(), binary()}
        ]
  def net_change(schedule, %Profile{} = profile, %Context{} = ctx, from, to) do
    schedule
    |> Enum.filter(&(is_integer(&1[:revision]) and &1.revision > from and &1.revision <= to))
    |> Enum.sort_by(& &1.revision)
    |> Enum.flat_map(&entries(profile, ctx, &1))
    |> Enum.group_by(&{&1.entity_id, &1.path})
    |> Enum.filter(fn {{_entity, path}, entries} ->
      List.first(entries).before[path] != List.last(entries).after[path]
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  @doc "All rows of the events that fall on one day."
  @spec day(Profile.t(), Context.t(), non_neg_integer(), [map()]) :: %{binary() => [map()]}
  def day(%Profile{} = profile, %Context{} = ctx, day, schedule) do
    from = NaiveDateTime.add(ctx.anchor, day * 86_400, :second)
    to = NaiveDateTime.add(from, 86_400, :second)

    parts =
      for e <- schedule,
          NaiveDateTime.compare(e.at, from) != :lt,
          NaiveDateTime.compare(e.at, to) == :lt,
          do: rows(profile, ctx, e, schedule)

    Map.new(tables(), fn t -> {t, Enum.flat_map(parts, &Map.get(&1, t, []))} end)
  end

  defp rows(profile, ctx, %{kind: :model} = e, schedule),
    do: activation(profile, ctx, e, schedule)

  defp rows(profile, ctx, e, schedule), do: change_set(profile, ctx, e, schedule)

  defp entries(profile, ctx, %{kind: :small} = e) do
    cfg = Profile.get(profile, ["configuration"])
    per = cfg["entries_per_set"]
    pair = div(e.n, 2)
    crafts = length(ctx.spacecraft)
    start = Hash.below(profile.seed, [:config_craft, pair], max(crafts - per, 1))
    back? = rem(e.n, 2) == 1

    for i <- 0..(per - 1) do
      craft = Enum.at(ctx.spacecraft, rem(start + i, crafts))
      change = {"source_ref", craft["name"], craft["name"] <> "-ALT"}
      entry(craft, change, back?)
    end
  end

  defp entries(_profile, ctx, %{kind: :fleet} = e) do
    # Even count of fleet edits: relay null -> "RELAY-A" -> null.
    back? = rem(e.n, 2) == 1

    for craft <- ctx.spacecraft do
      entry(craft, {"relay", nil, "RELAY-A"}, back?)
    end
  end

  defp entry(craft, {path, from, to}, back?) do
    {old, new} = if back?, do: {to, from}, else: {from, to}

    base = %{
      "relay" => nil,
      "source_ref" => craft["name"],
      "display_name" => craft["name"],
      "spacecraft_id" => craft["id"]
    }

    %{
      kind: "source_endpoint",
      entity_id: craft["endpoint"],
      path: path,
      new: new,
      base_value: old,
      before: Map.put(base, path, old),
      after: Map.put(base, path, new)
    }
  end

  defp change_set(profile, ctx, e, schedule) do
    seed = profile.seed
    mission = ctx.mission_id
    [author, approver | _] = ctx.operators ++ ctx.operators
    actor = fn o -> %{"id" => o["id"], "kind" => "user", "name" => o["name"]} end
    set_id = Hash.id("change_set", seed, [e.kind, e.n])
    change_id = Hash.id("config_change", seed, [e.kind, e.n])
    revision_id = Hash.id("config_revision", seed, [e.kind, e.n])
    entries = entries(profile, ctx, e)
    opened = NaiveDateTime.add(e.at, -3_600, :second)
    submitted = NaiveDateTime.add(e.at, -1_800, :second)
    reviewed = NaiveDateTime.add(e.at, -900, :second)

    summary =
      if e.kind == :fleet,
        do: "Fleet-wide relay edit #{e.n + 1}",
        else: "Source reference edit #{e.n + 1}"

    previous = Enum.find(schedule, &(&1[:revision] == e.revision - 1))
    base_revision = if previous, do: previous.revision, else: e.revision - 1
    digest = Base.encode16(:crypto.hash(:sha256, set_id), case: :lower)

    ops =
      entries
      |> Enum.with_index()
      |> Enum.map(fn {en, i} ->
        %{
          op_id: Hash.id("config_op", seed, [e.kind, e.n, i]),
          change_id: change_id,
          change_set_id: set_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          position: i,
          kind: en.kind,
          entity_id: en.entity_id,
          action: "update",
          payload: %{"changes" => [%{"path" => en.path, "value" => en.new}]},
          base: %{"values" => %{en.path => en.base_value}},
          touched_paths: [en.path]
        }
      end)

    revision_entries =
      entries
      |> Enum.with_index()
      |> Enum.map(fn {en, i} ->
        %{
          entry_id: Hash.id("config_entry", seed, [e.kind, e.n, i]),
          revision_id: revision_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          revision_number: e.revision,
          position: i,
          kind: en.kind,
          entity_id: en.entity_id,
          op: "update",
          before: en.before,
          after: en.after,
          paths: [en.path]
        }
      end)

    %{
      "fleet.mission_config_change_sets" => [
        %{
          change_set_id: set_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          state: "applied",
          version: 1 + length(entries),
          base_revision_number: base_revision,
          opened_by: actor.(author),
          opened_at: opened,
          submitted_by: actor.(author),
          submitted_at: submitted,
          reason: summary,
          policy_document: @policy,
          failure_document: nil,
          applied_revision_number: e.revision,
          closed_at: e.at,
          inserted_at: opened,
          updated_at: e.at,
          selections: %{},
          lane: "configuration"
        }
      ],
      "fleet.mission_config_changes" => [
        %{
          change_id: change_id,
          change_set_id: set_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          author: actor.(author),
          author_key: "user:" <> author["id"],
          staged_at: opened,
          summary: summary,
          source: %{"kind" => "console", "name" => "configuration"},
          state: "applied",
          position: 0,
          inserted_at: opened,
          updated_at: e.at
        }
      ],
      "fleet.mission_config_ops" => ops,
      "fleet.mission_config_reviews" => [
        %{
          review_id: Hash.id("config_review", seed, [e.kind, e.n]),
          change_set_id: set_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          decision: "approved",
          actor: actor.(approver),
          comment: nil,
          decided_at: reviewed,
          subject_version: 1 + length(entries),
          subject_digest: digest,
          policy_document: @policy,
          separated_from: [author["id"]],
          admin_mode: false
        }
      ],
      "fleet.mission_config_revisions" => [
        %{
          revision_id: revision_id,
          organization_id: ctx.organization_id,
          mission_id: mission,
          revision_number: e.revision,
          kind: "change_set",
          change_set_id: set_id,
          rolls_back_to: nil,
          applied_by: actor.(approver),
          applied_at: e.at,
          reason: summary,
          approvals: [],
          summary: summary,
          entry_count: length(entries),
          activation_id: nil,
          generation: nil,
          content_sha256: digest,
          submitted_by: actor.(author)
        }
      ],
      "fleet.mission_config_revision_entries" => revision_entries
    }
  end

  defp activation(profile, ctx, e, schedule) do
    seed = profile.seed
    [author, approver | _] = ctx.operators ++ ctx.operators
    doc = fn o -> Doc.wrap(%{"id" => o["id"], "kind" => "user", "display_name" => o["name"]}) end
    request_id = Hash.id("activation_request", seed, [e.n])
    models = Enum.filter(schedule, &(&1.kind == :model))
    next = Enum.find(models, &(&1.n == e.n + 1))
    sha = "binding_set:v1:" <> Base.encode16(:crypto.hash(:sha256, request_id), case: :lower)
    decided = NaiveDateTime.add(e.at, 600, :second)
    started = NaiveDateTime.add(decided, 5, :second)
    done = NaiveDateTime.add(started, 8 + Hash.below(seed, [:activation_ms, e.n], 20), :second)

    %{
      "fleet.activation_requests" => [
        %{
          activation_request_id: request_id,
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          binding_set_id: "mission_applications:" <> ctx.mission_id,
          binding_set_version: 2 + e.n,
          binding_set_content_sha256: sha,
          change_class: "mission_data_plane",
          state: if(next, do: "superseded", else: "approved"),
          requester_actor_kind: "user",
          requester_actor_id: author["id"],
          requester_actor_document: doc.(author),
          policy_document: Doc.wrap(@policy),
          requested_at: e.at,
          decided_at: decided,
          inserted_at: e.at,
          updated_at: done,
          metadata: Doc.wrap(%{"aged" => true}),
          superseded_by: next && Hash.id("activation_request", seed, [next.n]),
          superseded_at: next && next.at
        }
      ],
      "fleet.activation_decisions" => [
        %{
          activation_decision_id: Hash.id("activation_decision", seed, [e.n]),
          activation_request_id: request_id,
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          decision: "approved",
          actor_kind: "user",
          actor_id: approver["id"],
          actor_document: doc.(approver),
          reason: "Mission model revision #{e.n + 1}",
          decided_at: decided,
          inserted_at: decided
        }
      ],
      "fleet.activation_executions" => [
        %{
          activation_execution_id: Hash.id("activation_execution", seed, [e.n]),
          activation_request_id: request_id,
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          status: "succeeded",
          executor_actor_document:
            Doc.wrap(%{
              "id" => "cadence:activation_executor",
              "kind" => "service",
              "display_name" => "Cadence Activation Executor"
            }),
          activation_id: Hash.id("activation", seed, [e.n]),
          generation: 2 + e.n,
          binding_set_content_sha256: sha,
          error_document: %{},
          started_at: started,
          completed_at: done,
          inserted_at: started,
          updated_at: done
        }
      ]
    }
  end
end
