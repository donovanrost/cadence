defmodule Cadence.History.PlanningRows do
  @moduledoc """
  The contact planning history of one day: one plan per 6 h window that books a pass for every
  spacecraft flown in that window, with what the planner leaves behind for each pass (a requirement
  and its version, a run, a search, an opportunity snapshot), the plan's version, its refs, its
  submission and approval, and the execution items that booked the reservations H1's contact rows
  hold.

  Everything hangs on the pass keys of `Cadence.History.Passes`, so the snapshot's opportunity ref is
  the reservation's, an execution item points at the reservation it booked and completes when that
  reservation was inserted. A plan is made `lead_hours` before its window opens and approved by the
  second operator `approval_minutes` later; its state is `reserved` (windows that ended) with the
  requirements `closed` once their window is over.

  Shapes come from the product's row readers (`docs/how-to/aged-snapshots-and-timing-sweeps.md`, "What the history holds").
  """

  alias Cadence.History.{ContactRows, Context, Doc, Hash, Profile}

  @window 21_600
  @tables ~w(
    contact_planning.contact_requirements contact_planning.contact_requirement_versions
    contact_planning.contact_plans contact_planning.contact_plan_versions
    contact_planning.contact_planning_runs contact_planning.contact_planning_searches
    contact_planning.contact_opportunity_snapshots contact_planning.contact_plan_opportunity_refs
    contact_planning.contact_plan_requirement_refs contact_planning.contact_plan_run_refs
    contact_planning.contact_plan_submissions contact_planning.contact_plan_approvals
    contact_planning.contact_plan_execution_items
  )

  @doc "The table names this module writes, in load order."
  @spec tables() :: [binary()]
  def tables, do: @tables

  @doc "Ids of one plan (day and window)."
  @spec plan_id(Profile.t(), non_neg_integer(), non_neg_integer()) :: binary()
  def plan_id(profile, day, window), do: Hash.id("contact_plan", profile.seed, [day, window])

  @doc "All planning rows for the passes of one day, keyed by `schema.table`."
  @spec day(Profile.t(), Context.t(), non_neg_integer(), [map()]) :: %{binary() => [map()]}
  def day(%Profile{} = profile, %Context{} = ctx, day, passes) do
    day_start = NaiveDateTime.add(ctx.anchor, day * 86_400, :second)

    parts =
      passes
      |> Enum.group_by(& &1.window)
      |> Enum.sort()
      |> Enum.map(fn {w, window_passes} ->
        plan(
          profile,
          ctx,
          day,
          w,
          NaiveDateTime.add(day_start, w * @window, :second),
          window_passes
        )
      end)

    Map.new(@tables, fn t -> {t, Enum.flat_map(parts, &Map.get(&1, t, []))} end)
  end

  defp plan(profile, ctx, day, w, window_start, passes) do
    passes = Enum.sort_by(passes, & &1.craft)
    window_end = NaiveDateTime.add(window_start, @window, :second)
    lead = Profile.get(profile, ["planning", "lead_hours"]) * 3600
    t0 = NaiveDateTime.add(window_start, -lead, :second)
    approval_minutes = Profile.get(profile, ["planning", "approval_minutes"])
    drafted = NaiveDateTime.add(t0, 600, :second)
    submitted = NaiveDateTime.add(t0, 1_800, :second)
    approved = NaiveDateTime.add(t0, approval_minutes * 60, :second)
    [author, approver | _] = ctx.operators ++ ctx.operators
    plan_id = plan_id(profile, day, w)

    items =
      Enum.with_index(
        passes,
        &item(profile, ctx, &1, &2, %{
          t0: t0,
          window_start: window_start,
          window_end: window_end,
          closed?: NaiveDateTime.compare(window_end, ctx.history_end) != :gt
        })
      )

    completed = items |> Enum.map(& &1.done_at) |> Enum.max(NaiveDateTime)
    sha = sha([:plan, plan_id])

    base = %{
      "contact_planning.contact_requirements" => Enum.map(items, & &1.requirement),
      "contact_planning.contact_requirement_versions" =>
        Enum.map(items, & &1.requirement_version),
      "contact_planning.contact_planning_runs" => Enum.map(items, & &1.run),
      "contact_planning.contact_planning_searches" => Enum.map(items, & &1.search),
      "contact_planning.contact_opportunity_snapshots" => Enum.map(items, & &1.snapshot),
      "contact_planning.contact_plan_opportunity_refs" => Enum.map(items, & &1.opportunity_ref),
      "contact_planning.contact_plan_requirement_refs" => Enum.map(items, & &1.requirement_ref),
      "contact_planning.contact_plan_run_refs" => Enum.map(items, & &1.run_ref),
      "contact_planning.contact_plan_execution_items" => Enum.map(items, & &1.execution)
    }

    Map.merge(base, %{
      "contact_planning.contact_plans" => [
        %{
          contact_plan_id: plan_id,
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          current_version: 1,
          lifecycle_state: "reserved",
          created_by: author["id"],
          lifecycle_changed_by: "cadence",
          lifecycle_changed_at: completed,
          lifecycle_reason: "all passes reserved",
          approved_version: 1,
          approved_at: approved,
          approved_by: approver["id"],
          inserted_at: drafted,
          updated_at: completed,
          operation_id: nil
        }
      ],
      "contact_planning.contact_plan_versions" => [
        %{
          contact_plan_version_id: Hash.id("contact_plan_version", profile.seed, [plan_id, 1]),
          contact_plan_id: plan_id,
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          version: 1,
          requirement_refs_document:
            Doc.wrap(%{
              "requirements" => Enum.map(items, &%{"id" => &1.requirement_id, "version" => 1})
            }),
          planning_run_refs_document: Doc.wrap(%{"runs" => Enum.map(items, & &1.run_id)}),
          selected_snapshot_ids: Enum.map(items, & &1.snapshot_id),
          rejected_snapshot_ids: [],
          locked_snapshot_ids: [],
          coverage_document: Doc.wrap(%{"requirements" => Enum.map(items, & &1.coverage)}),
          conflict_document: Doc.wrap(%{"items" => []}),
          unsatisfied_document: Doc.wrap(%{"clear" => true, "requirements" => []}),
          policy_snapshot_document: Doc.wrap(%{"aged" => true}),
          rationale:
            "Daily downlink plan for the window #{NaiveDateTime.to_iso8601(window_start)}Z",
          content_sha256: sha,
          created_by: author["id"],
          created_at: drafted,
          pass_count: length(items),
          passes_start_at: items |> Enum.map(& &1.snapshot.starts_at) |> Enum.min(NaiveDateTime),
          passes_end_at: items |> Enum.map(& &1.snapshot.ends_at) |> Enum.max(NaiveDateTime),
          pass_seconds:
            items
            |> Enum.map(&NaiveDateTime.diff(&1.snapshot.ends_at, &1.snapshot.starts_at))
            |> Enum.sum()
        }
      ],
      "contact_planning.contact_plan_submissions" => [
        %{
          contact_plan_submission_id: Hash.id("contact_plan_submission", profile.seed, [plan_id]),
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          contact_plan_id: plan_id,
          contact_plan_version: 1,
          round: 1,
          actor_document: actor(author),
          note: nil,
          unchanged: false,
          acknowledgements_document: [],
          submitted_at: submitted,
          policy_document: nil
        }
      ],
      "contact_planning.contact_plan_approvals" => [
        %{
          contact_plan_approval_id: Hash.id("contact_plan_approval", profile.seed, [plan_id]),
          organization_id: ctx.organization_id,
          mission_id: ctx.mission_id,
          contact_plan_id: plan_id,
          contact_plan_version: 1,
          decision: "approved",
          content_sha256: sha,
          reason: nil,
          actor_id: approver["id"],
          actor_document: actor(approver),
          decided_at: approved,
          inserted_at: approved,
          actor_kind: "user",
          automation_grant_id: nil,
          automation_grant_content_sha256: nil,
          exceptions_document: [],
          policy_document: nil,
          separated_from: [author["id"]],
          skipped_document: nil
        }
      ]
    })
  end

  defp item(profile, ctx, pass, order, w) do
    craft = Enum.at(ctx.spacecraft, pass.craft)
    station = Enum.at(ctx.stations, pass.station)
    ids = ContactRows.ids(profile, pass)
    seed = profile.seed
    key = pass.key
    req_id = Hash.id("contact_requirement", seed, [key])
    run_id = Hash.id("contact_planning_run", seed, [key])
    search_id = Hash.id("contact_planning_search", seed, [key])
    snap_id = Hash.id("contact_opportunity_snapshot", seed, [key])
    plan_id = plan_id_of(w, profile, ctx, pass)
    t0 = w.t0
    reserved_at = NaiveDateTime.add(pass.planned_aos, -2 * 86_400, :second)

    started =
      NaiveDateTime.add(
        t0,
        Profile.get(profile, ["planning", "approval_minutes"]) * 60 + 60,
        :second
      )

    done = if NaiveDateTime.compare(reserved_at, started) == :lt, do: started, else: reserved_at
    route_key = "#{craft["id"]}:#{station["profile_id"]}"

    binding = %{
      "spacecraft_id" => craft["id"],
      "route_key" => route_key,
      "provider_id" => station["provider_id"],
      "delivery_profile_ref" => %{"id" => station["profile_id"]}
    }

    opp_ref = Hash.id("opp", seed, [key])
    run_start = NaiveDateTime.add(t0, 120, :second)
    run_end = NaiveDateTime.add(run_start, 20, :second)
    versioned = sha([:requirement, req_id])

    %{
      requirement_id: req_id,
      run_id: run_id,
      snapshot_id: snap_id,
      done_at: done,
      coverage: %{
        "contact_requirement_id" => req_id,
        "contact_requirement_version" => 1,
        "satisfied" => true,
        "facts" => %{"selected_count" => 1},
        "hard_failures" => [],
        "search_failures" => []
      },
      requirement: %{
        contact_requirement_id: req_id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        current_version: 1,
        # R103 made this NOT NULL: the created_at of the current version row (below).
        current_version_at: t0,
        lifecycle_state: if(w.closed?, do: "closed", else: "active"),
        created_by: "cadence",
        lifecycle_changed_by: "cadence",
        lifecycle_changed_at: if(w.closed?, do: w.window_end, else: t0),
        lifecycle_reason: if(w.closed?, do: "window elapsed", else: "created"),
        inserted_at: t0,
        updated_at: if(w.closed?, do: w.window_end, else: t0)
      },
      requirement_version: %{
        contact_requirement_version_id: Hash.id("contact_requirement_version", seed, [key]),
        contact_requirement_id: req_id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        version: 1,
        spacecraft_id: craft["id"],
        service_direction: "downlink",
        contact_intent: "recurring_payload_downlink",
        earliest_start: w.window_start,
        latest_end: w.window_end,
        success_measure: "minimum_duration",
        minimum_duration_seconds: 300,
        preferred_duration_seconds: 300,
        minimum_data_volume_bytes: nil,
        contact_count: 1,
        minimum_separation_seconds: 0,
        priority: "routine",
        provider_constraints_document: Doc.wrap(%{"allowed" => [], "excluded" => []}),
        station_constraints_document: Doc.wrap(%{"allowed" => [], "excluded" => []}),
        policy_constraints_document: Doc.wrap(%{}),
        approval_policy_document: Doc.wrap(%{"mode" => "manual"}),
        rationale: "Daily downlink for #{craft["name"]}",
        metadata: Doc.wrap(%{"aged" => true}),
        content_sha256: versioned,
        created_by: "cadence",
        created_at: t0,
        max_gap_seconds: nil
      },
      run: %{
        contact_planning_run_id: run_id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_requirement_id: req_id,
        contact_requirement_version: 1,
        lifecycle_state: "completed",
        requested_by: "cadence",
        started_at: run_start,
        completed_at: run_end,
        summary_document: Doc.wrap(%{"searches" => 1, "opportunities" => 1}),
        inserted_at: run_start,
        updated_at: run_end
      },
      search: %{
        contact_planning_search_id: search_id,
        contact_planning_run_id: run_id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        route_key: route_key,
        route_order: 0,
        provider_id: station["provider_id"],
        provider_version: 1,
        provider_account_id: nil,
        provider_account_version: nil,
        provider_account_grant_id: nil,
        provider_account_grant_version: nil,
        provider_display_name: station["name"],
        outcome: "succeeded_with_results",
        opportunity_count: 1,
        route_binding_document: Doc.wrap(binding),
        readiness_document: Doc.wrap(%{}),
        error_document: Doc.wrap(%{}),
        content_sha256: sha([:search, search_id]),
        started_at: run_start,
        completed_at: run_end,
        inserted_at: run_end
      },
      snapshot: %{
        contact_opportunity_snapshot_id: snap_id,
        contact_planning_run_id: run_id,
        contact_planning_search_id: search_id,
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_requirement_id: req_id,
        contact_requirement_version: 1,
        provider_opportunity_ref: opp_ref,
        starts_at: pass.planned_aos,
        ends_at: pass.planned_los,
        expires_at: pass.planned_los,
        availability: "available",
        estimated_capacity_document: Doc.wrap(%{}),
        synthetic: false,
        normalized_opportunity_document: %{
          "value" =>
            Doc.encode(%{
              "ground_station_ref" => station["code"],
              "provider_opportunity_ref" => opp_ref,
              "route_key" => route_key,
              "delivery_profile_ref" => station["profile_id"],
              "starts_at" => pass.planned_aos,
              "ends_at" => pass.planned_los
            }),
          "shared_route" => false,
          "shared_orbit" => false
        },
        evaluation_document: Doc.wrap(%{"satisfied" => true}),
        eligible: true,
        content_sha256: sha([:snapshot, snap_id]),
        captured_at: run_end,
        inserted_at: run_end
      },
      opportunity_ref: %{
        contact_plan_opportunity_ref_id: Hash.id("contact_plan_opportunity_ref", seed, [key]),
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_plan_id: plan_id,
        contact_plan_version: 1,
        contact_opportunity_snapshot_id: snap_id,
        disposition: "selected",
        selection_order: order,
        reason_document: Doc.wrap(%{})
      },
      requirement_ref: %{
        contact_plan_requirement_ref_id: Hash.id("contact_plan_requirement_ref", seed, [key]),
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_plan_id: plan_id,
        contact_plan_version: 1,
        contact_requirement_id: req_id,
        contact_requirement_version: 1
      },
      run_ref: %{
        contact_plan_run_ref_id: Hash.id("contact_plan_run_ref", seed, [key]),
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_plan_id: plan_id,
        contact_plan_version: 1,
        contact_planning_run_id: run_id
      },
      execution: %{
        contact_plan_execution_item_id: Hash.id("contact_plan_execution_item", seed, [key]),
        organization_id: ctx.organization_id,
        mission_id: ctx.mission_id,
        contact_plan_id: plan_id,
        contact_plan_version: 1,
        contact_opportunity_snapshot_id: snap_id,
        idempotency_key: Hash.id("plan_item_key", seed, [key]),
        lifecycle_state: "reserved",
        provider_reservation_id: ids.reservation,
        attempt_count: 1,
        last_error_document: Doc.wrap(%{}),
        started_at: started,
        completed_at: done,
        inserted_at: t0,
        updated_at: done
      }
    }
  end

  defp plan_id_of(_w, profile, ctx, pass) do
    day = div(NaiveDateTime.diff(pass.planned_aos, ctx.anchor), 86_400)
    plan_id(profile, day, pass.window)
  end

  defp actor(operator),
    do: Doc.wrap(%{"kind" => "user", "id" => operator["id"], "name" => operator["name"]})

  defp sha(parts),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(parts, [:deterministic]))
      |> Base.encode16(case: :lower)
end
