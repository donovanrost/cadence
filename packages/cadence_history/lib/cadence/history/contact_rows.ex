defmodule Cadence.History.ContactRows do
  @moduledoc """
  The rows of one flown (or missed) pass: scheduled contact, provider reservation, realized contact,
  pass result, the contact's operational events and, for a moved or ended-early pass, its contact
  action.

  Ids are hashes of the pass key, so a pass's rows reference each other without any lookup. Values
  that the product derives from a real provider exchange (documents, counters) are shaped from the
  schema and the product's own readers (see `docs/how-to/aged-snapshots-and-timing-sweeps.md`, "What the history holds").
  """

  alias Cadence.History.{Context, Doc, Hash, Profile}

  @packets_per_second 5.96
  @bytes_per_frame 1_100

  @doc "Ids of one pass, shared with the commands and observations that reference it."
  @spec ids(Profile.t(), map()) :: %{
          scheduled: binary(),
          reservation: binary(),
          realized: binary()
        }
  def ids(%Profile{seed: seed}, pass) do
    %{
      scheduled: Hash.id("scheduled_contact", seed, [pass.key]),
      reservation: Hash.id("provider_reservation", seed, [pass.key]),
      realized: Hash.id("realized_contact", seed, [pass.key])
    }
  end

  @doc "All rows of a pass, keyed by `schema.table`."
  @spec rows(Profile.t(), Context.t(), map()) :: %{binary() => [map()]}
  def rows(%Profile{} = profile, %Context{} = ctx, pass) do
    craft = Enum.at(ctx.spacecraft, pass.craft)
    station = Enum.at(ctx.stations, pass.station)
    ids = ids(profile, pass)
    flown? = pass.outcome != :missed

    base = %{
      "contacts.scheduled_contacts" => [scheduled(profile, ctx, pass, craft, ids)],
      "contacts.scheduled_contact_revisions" => [revision(profile, ctx, pass, craft, ids)],
      "contacts.provider_reservations" => [reservation(profile, ctx, pass, craft, station, ids)],
      "contacts.contact_pass_results" => [result(profile, ctx, pass, craft, station, ids)]
    }

    if flown? do
      realized = realized(ctx, pass, craft, ids)

      Map.merge(base, %{
        "contacts.realized_contacts" => [realized],
        "platform.operational_events" =>
          [
            interval_event(
              ctx,
              "scheduled_contact_interval",
              pass,
              craft,
              ids.scheduled,
              pass.planned_aos,
              ids
            ),
            interval_event(
              ctx,
              "realized_contact_interval",
              pass,
              craft,
              ids.realized,
              pass.actual_aos,
              ids
            )
          ] ++ action_events(profile, ctx, pass, craft, ids),
        "contacts.contact_actions" => actions(profile, ctx, pass, craft, ids)
      })
    else
      Map.merge(base, %{"platform.operational_events" => [], "contacts.contact_actions" => []})
    end
  end

  defp scheduled(profile, ctx, pass, craft, ids) do
    %{
      scheduled_contact_id: ids.scheduled,
      mission_id: ctx.mission_id,
      source_endpoint_refs: [craft["endpoint"]],
      path_documents: %{"items" => []},
      path_template_ref_documents: %{"items" => []},
      link_assignment_ref_documents: %{"items" => []},
      starts_at: pass.planned_aos,
      ends_at: pass.planned_los,
      provider_contact_ref: provider_contact_ref(profile, pass),
      lifecycle_state: if(pass.outcome == :missed, do: "expired", else: "completed"),
      contact_intents: ["telemetry_downlink"],
      realized_contact_id: if(pass.outcome == :missed, do: nil, else: ids.realized),
      metadata: Doc.wrap(%{"aged" => true}),
      inserted_at: NaiveDateTime.add(pass.planned_aos, -2 * 86_400, :second),
      organization_id: ctx.organization_id
    }
  end

  defp revision(profile, ctx, pass, craft, ids) do
    created = NaiveDateTime.add(pass.planned_aos, -2 * 86_400, :second)

    %{
      scheduled_contact_revision_id:
        Hash.id("scheduled_contact_revision", profile.seed, [pass.key]),
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      scheduled_contact_id: ids.scheduled,
      revision: 1,
      provider_reservation_change_id: nil,
      snapshot_document:
        Doc.wrap(%{
          "starts_at" => pass.planned_aos,
          "ends_at" => pass.planned_los,
          "source_endpoint_refs" => [craft["endpoint"]],
          "lifecycle_state" => "scheduled"
        }),
      reason_document: Doc.wrap(%{"reason" => "booked"}),
      created_by: "system",
      created_at: created
    }
  end

  defp reservation(profile, ctx, pass, craft, station, ids) do
    missed? = pass.outcome == :missed
    inserted = NaiveDateTime.add(pass.planned_aos, -2 * 86_400, :second)

    %{
      provider_reservation_id: ids.reservation,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      provider_profile_id: station["profile_id"],
      provider_profile_version: 1,
      scheduled_contact_id: ids.scheduled,
      provider_opportunity_ref: Hash.id("opp", profile.seed, [pass.key]),
      provider_contact_ref: provider_contact_ref(profile, pass),
      idempotency_key: Hash.id("idem", profile.seed, [pass.key]),
      lifecycle_state: if(missed?, do: "failed", else: "completed"),
      provider_status: if(missed?, do: "failed", else: "completed"),
      spacecraft_id: craft["id"],
      provider_spacecraft_ref: craft["name"],
      source_endpoint_refs: [craft["endpoint"]],
      starts_at: pass.planned_aos,
      ends_at: pass.planned_los,
      request_document:
        Doc.wrap(%{"opportunity_ref" => Hash.id("opp", profile.seed, [pass.key])}),
      response_document: Doc.wrap(%{"status" => if(missed?, do: "failed", else: "completed")}),
      requested_snapshot_document: snapshot(pass, missed?),
      provider_confirmed_snapshot_document: snapshot(pass, missed?),
      cadence_accepted_snapshot_document: snapshot(pass, missed?),
      attempt_count: 1,
      last_reconciled_at: NaiveDateTime.add(pass.planned_los, 120, :second),
      metadata: Doc.wrap(%{"aged" => true}),
      inserted_at: inserted,
      updated_at: NaiveDateTime.add(pass.planned_los, 120, :second),
      provider_id: station["provider_id"],
      provider_version: 1,
      transport_id: station["transport_id"],
      transport_version: station["transport_version"],
      pass_phase: "closed",
      delivery_state: if(missed?, do: "failed", else: "ended"),
      provider_revision: if(pass.moved, do: 2, else: 1),
      # Closed with its result (`result/6`: five minutes after LOS).
      pass_closed_at: NaiveDateTime.add(pass.planned_los, 300, :second)
    }
  end

  defp snapshot(pass, missed?) do
    Doc.wrap(%{
      "starts_at" => pass.planned_aos,
      "ends_at" => pass.planned_los,
      "status" => if(missed?, do: "failed", else: "completed"),
      "pass_phase" => "closed",
      "delivery_state" => if(missed?, do: "failed", else: "ended")
    })
  end

  defp realized(ctx, pass, craft, ids) do
    %{
      realized_contact_id: ids.realized,
      mission_id: ctx.mission_id,
      scheduled_contact_id: ids.scheduled,
      source_endpoint_refs: [craft["endpoint"]],
      path_documents: %{"items" => []},
      clock_mode: "live",
      initial_time: pass.actual_aos,
      lifecycle_state: "completed",
      realized_at: pass.actual_aos,
      metadata: Doc.wrap(%{"completed_at" => pass.actual_los, "aged" => true}),
      inserted_at: pass.actual_aos,
      organization_id: ctx.organization_id
    }
  end

  defp result(profile, ctx, pass, craft, station, ids) do
    planned = NaiveDateTime.diff(pass.planned_los, pass.planned_aos)
    flown = if pass.actual_aos, do: NaiveDateTime.diff(pass.actual_los, pass.actual_aos), else: 0
    frames = round(flown * @packets_per_second)
    closed = NaiveDateTime.add(pass.planned_los, 300, :second)

    %{
      provider_reservation_id: ids.reservation,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      provider_id: station["provider_id"],
      scheduled_contact_id: ids.scheduled,
      realized_contact_id: if(flown > 0, do: ids.realized, else: nil),
      spacecraft_id: craft["id"],
      ground_station_ref: station["id"],
      antenna_ref: "antenna-#{1 + Hash.below(profile.seed, [:antenna, pass.key], 6)}",
      planned_aos: pass.planned_aos,
      planned_los: pass.planned_los,
      actual_aos: pass.actual_aos,
      actual_los: pass.actual_los,
      planned_seconds: planned,
      flown_seconds: flown,
      planned_bytes: round(planned * @packets_per_second) * @bytes_per_frame,
      provider_bytes: frames * @bytes_per_frame,
      provider_frames: frames,
      provider_packets: frames,
      received_bytes: frames * @bytes_per_frame,
      received_frames: frames,
      observations: %{"samples" => round(flown * 85.8)},
      outcome: outcome(pass.outcome),
      cause: if(pass.outcome == :missed, do: "provider_no_show", else: nil),
      cause_source: if(pass.outcome == :missed, do: "provider", else: nil),
      owner: if(pass.outcome == :missed, do: "provider", else: "unknown"),
      disputable: pass.outcome == :missed,
      provider_reported_at: NaiveDateTime.add(pass.planned_los, 60, :second),
      closed_at: closed,
      result_document: Doc.wrap(%{"aged" => true}),
      inserted_at: NaiveDateTime.add(pass.planned_los, 60, :second),
      updated_at: closed
    }
  end

  defp outcome(:realized), do: "realized"
  defp outcome(:partial), do: "partial"
  defp outcome(:missed), do: "missed"

  defp provider_contact_ref(profile, pass), do: Hash.id("contact", profile.seed, [pass.key])

  defp interval_event(ctx, kind, pass, craft, contact_id, at, ids) do
    payload = %{
      "contact_id" => contact_id,
      "scheduled_contact_id" => ids.scheduled,
      "realized_contact_id" => ids.realized,
      "starts_at" => at,
      "ends_at" =>
        if(kind == "scheduled_contact_interval", do: pass.planned_los, else: pass.actual_los),
      "status" => "completed",
      "lifecycle_state" => "completed",
      "source_endpoint_refs" => [craft["endpoint"]]
    }

    source_kind =
      if kind == "scheduled_contact_interval", do: "scheduled_contact", else: "realized_contact"

    event(ctx, %{
      id: "operational_event:#{kind}:#{contact_id}",
      category: "contact",
      kind: kind,
      severity: "info",
      at: at,
      subject: %{"kind" => "contact", "id" => contact_id},
      scope: %{"contact_id" => contact_id, "source_endpoint_refs" => [craft["endpoint"]]},
      causality: %{
        "correlation_id" => contact_id,
        "source_record_kind" => source_kind,
        "source_record_id" => contact_id
      },
      payload: payload
    })
  end

  # An operational event row from its parts (`e`: id, category, kind, severity, at, subject, scope,
  # causality, payload).
  defp event(ctx, e) do
    at = e.at

    %{
      event_id: e.id,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      occurred_at: at,
      recorded_at: at,
      effective_at: at,
      category: e.category,
      kind: e.kind,
      severity: e.severity,
      subject_kind: e.subject["kind"],
      subject_id: e.subject["id"],
      correlation_id: e.causality["correlation_id"],
      causation_event_id: nil,
      source_record_kind: e.causality["source_record_kind"],
      source_record_id: e.causality["source_record_id"],
      job_id: nil,
      replay_run_id: nil,
      import_run_id: nil,
      actor_document: Doc.wrap(%{"kind" => "system"}),
      scope_document: Doc.wrap(e.scope),
      causality_document: Doc.wrap(e.causality),
      payload_document: Doc.wrap(e.payload),
      previous_document: Doc.wrap(%{}),
      current_document: Doc.wrap(e.payload),
      metadata_document: Doc.wrap(%{"aged" => true}),
      inserted_at: at
    }
  end

  # A moved booking (profile `provider_changes`) leaves a contact action; a partial pass ended early.
  defp actions(profile, ctx, pass, craft, ids) do
    cond do
      pass.moved ->
        [action(profile, ctx, pass, craft, ids, "contact_window_moved", pass.planned_aos)]

      pass.outcome == :partial ->
        [action(profile, ctx, pass, craft, ids, "realized_contact_ended_early", pass.actual_los)]

      true ->
        []
    end
  end

  defp action_events(profile, ctx, pass, craft, ids) do
    for row <- actions(profile, ctx, pass, craft, ids) do
      event(ctx, %{
        id: "operational_event:contact_action:#{row.contact_action_id}",
        category: "contact",
        kind: row.action_kind,
        severity: "warning",
        at: row.occurred_at,
        subject: %{"kind" => "contact", "id" => ids.realized},
        scope: %{
          "contact_id" => ids.realized,
          "scheduled_contact_id" => ids.scheduled,
          "realized_contact_id" => ids.realized
        },
        causality: %{
          "correlation_id" => ids.realized,
          "source_record_kind" => "contact_action",
          "source_record_id" => row.contact_action_id
        },
        payload: %{
          "contact_action_id" => row.contact_action_id,
          "action_kind" => row.action_kind,
          "occurred_at" => row.occurred_at
        }
      })
    end
  end

  defp action(profile, ctx, pass, _craft, ids, kind, at) do
    %{
      contact_action_id: Hash.id("contact_action", profile.seed, [pass.key, kind]),
      mission_id: ctx.mission_id,
      scheduled_contact_id: ids.scheduled,
      realized_contact_id: ids.realized,
      action_kind: kind,
      reason:
        if(kind == "contact_window_moved", do: "provider_change", else: "operator_ended_early"),
      actor_document: Doc.wrap(%{"kind" => "system"}),
      metadata_document: Doc.wrap(%{"aged" => true}),
      occurred_at: at,
      inserted_at: at,
      organization_id: ctx.organization_id
    }
  end
end
