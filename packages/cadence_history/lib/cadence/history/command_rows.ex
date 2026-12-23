defmodule Cadence.History.CommandRows do
  @moduledoc """
  One day of command history: the groups requested that day and, for every member request, its queue
  entry, release attempt(s) and verifier instances.

  A request waits for the spacecraft's next flown pass, is released inside it and verified inside the
  same pass, so the queue wait is the real gap to the next pass. The end-state mix, the retry rate and
  the residual open set come from the profile. Rows are returned keyed by `schema.table`.
  """

  alias Cadence.History.{ContactRows, Context, Doc, GroupRows, Hash, Passes, Profile}

  @verifiers %{
    "NOOP" => ["Uplink started", "Accepted on board"],
    "RESET_COUNTERS" => ["Uplink started", "Accepted on board"],
    "SET_MODE" => ["Uplink started", "Accepted on board", "Mode applied"]
  }

  @doc "All command rows requested on one day, keyed by table."
  @spec day(Profile.t(), Context.t(), non_neg_integer()) :: %{binary() => [map()]}
  def day(%Profile{} = profile, %Context{} = ctx, day) do
    groups = GroupRows.groups(profile, ctx, day)

    members =
      Enum.flat_map(groups, fn group ->
        for {craft, t} <- Enum.with_index(group.targets),
            {name, c} <- Enum.with_index(group.commands),
            do: member(profile, ctx, group, craft, name, group.slot * 3 + c, t)
      end)

    %{
      "commanding.command_groups" => Enum.map(groups, &GroupRows.row(ctx, &1)),
      "commanding.command_requests" => Enum.map(members, & &1.request),
      "commanding.command_queue_entries" => Enum.map(members, & &1.queue),
      "commanding.command_release_attempts" => Enum.flat_map(members, & &1.attempts),
      "commanding.command_verifier_instances" => Enum.flat_map(members, & &1.verifiers),
      "commanding.command_approvals" =>
        for(%{group: %{awaiting?: false}} = m <- Enum.map(members, & &1.m), do: approval(m)),
      "commanding.command_group_events" =>
        Enum.flat_map(groups, fn group ->
          events(ctx, group, for(%{m: %{group: g} = m} <- members, g.id == group.id, do: m))
        end)
    }
  end

  # The second GO of a group, per member (the product's `record_not_required` is for groups that
  # need no second GO; every aged group that is decided had one).
  defp approval(m) do
    decider = decider(m.ctx, m.group.operator)

    %{
      command_approval_id: Hash.id("command_approval", m.profile.seed, m.key),
      organization_id: m.ctx.organization_id,
      mission_id: m.ctx.mission_id,
      command_request_id: m.request_id,
      decision: "approved",
      decided_by_document:
        Doc.wrap(%{"kind" => "user", "id" => decider["id"], "name" => decider["name"]}),
      decided_at: NaiveDateTime.add(m.group.requested_at, 300, :second),
      reason: nil,
      metadata_document: Doc.wrap(%{"command_group_id" => m.group.id}),
      inserted_at: NaiveDateTime.add(m.group.requested_at, 300, :second),
      updated_at: NaiveDateTime.add(m.group.requested_at, 300, :second),
      subject_digest: Base.encode16(:crypto.hash(:sha256, m.request_id), case: :lower),
      separated_from: [m.group.operator["id"]],
      admin_mode: false
    }
  end

  defp decider(ctx, operator),
    do: Enum.find(ctx.operators, &(&1["id"] != operator["id"])) || operator

  # A group's timeline: submitted, the second GO, one `member_failed` per failed member and `completed`
  # when every member is final. Ids and payloads are the product's (`Queue.Groups.Timeline`), whose
  # sweep writes the same ids with `on_conflict: :nothing`, so it adds nothing to these groups.
  defp events(ctx, group, members) do
    requester = group.operator
    decider = decider(ctx, requester)

    base = %{
      command_group_id: group.id,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id
    }

    submitted =
      Map.merge(base, %{
        event_id: "command_group_event_submitted_#{group.id}",
        kind: "submitted",
        actor_document: Doc.wrap(%{"actor_kind" => "user", "user_id" => requester["id"]}),
        at: group.requested_at,
        payload_document: Doc.wrap(%{"members" => length(members), "second_go_required" => true})
      })

    approved =
      if group.awaiting?,
        do: [],
        else: [
          Map.merge(base, %{
            event_id: "command_group_event_approved_#{group.id}",
            kind: "approved",
            actor_document: Doc.wrap(%{"actor_kind" => "user", "user_id" => decider["id"]}),
            at: NaiveDateTime.add(group.requested_at, 300, :second),
            payload_document: Doc.wrap(%{"members" => length(members)})
          })
        ]

    finals = Enum.map(members, &{&1, final(&1)})

    failed =
      for {m, {at, {:failed, reason}}} <- finals,
          do:
            Map.merge(base, %{
              event_id: "command_group_event_member_failed_#{m.request_id}",
              kind: "member_failed",
              actor_document: Doc.wrap(%{"actor_kind" => "system"}),
              at: at,
              payload_document:
                Doc.wrap(%{
                  "command_request_id" => m.request_id,
                  "command_id" => m.command["id"],
                  "spacecraft_id" => m.craft["id"],
                  "target_index" => m.index,
                  "position" => m.serial,
                  "reason" => reason,
                  "later_members_stopped" => 0
                })
            })

    [submitted] ++ approved ++ failed ++ completed(base, group, finals)
  end

  defp completed(base, group, finals) do
    if finals != [] and Enum.all?(finals, fn {_m, {at, _}} -> at != nil end) do
      counts =
        Enum.frequencies_by(finals, fn
          {_m, {_at, {:failed, reason}}} -> reason
          {_m, {_at, outcome}} -> Atom.to_string(outcome)
        end)

      at = finals |> Enum.map(fn {_m, {at, _}} -> at end) |> Enum.max(NaiveDateTime)

      [
        Map.merge(base, %{
          event_id: "command_group_event_completed_#{group.id}",
          kind: "completed",
          actor_document: Doc.wrap(%{"actor_kind" => "system"}),
          at: at,
          payload_document: Doc.wrap(%{"members" => counts})
        })
      ]
    else
      []
    end
  end

  # When a member became final and how, or `{nil, :open}` while it still waits.
  defp final(%{outcome: :released, attempts: attempts}) do
    last = List.last(attempts)
    at = NaiveDateTime.add(last.released_at, 30, :second)

    if last.verification == :failed,
      do: {at, {:failed, "verify_failed"}},
      else: {at, :verified}
  end

  defp final(%{outcome: :release_failed, attempts: [failed]}) do
    {NaiveDateTime.add(failed.attempted_at, 30, :second), {:failed, "release_failed"}}
  end

  defp final(%{outcome: :expired, expires_at: at}), do: {at, :canceled}

  defp final(%{outcome: :canceled, at: at}),
    do: {NaiveDateTime.add(at, 3_600, :second), :canceled}

  defp final(_open), do: {nil, :open}

  # One member: a command for one spacecraft of a group. `m` carries what every step needs.
  defp member(profile, ctx, group, craft_index, name, serial, index) do
    key = [group.day, group.slot, craft_index, serial]

    m = %{
      profile: profile,
      ctx: ctx,
      group: group,
      craft_index: craft_index,
      craft: Enum.at(ctx.spacecraft, craft_index),
      command: ctx.commands[name],
      serial: serial,
      index: index,
      key: key,
      request_id: Hash.id("command_request", profile.seed, key),
      entry_id: Hash.id("command_queue_entry", profile.seed, key),
      at: NaiveDateTime.add(group.requested_at, 400, :second),
      expires_at: NaiveDateTime.add(group.requested_at, 86_400, :second),
      end_state: end_state(profile, key)
    }

    {outcome, attempts} = outcome(m)
    m = Map.merge(m, %{outcome: outcome, attempts: attempts})

    %{
      m: m,
      request: request_row(m),
      queue: queue_row(m),
      attempts: Enum.map(attempts, & &1.row),
      verifiers: Enum.flat_map(attempts, &verifier_rows(m, &1))
    }
  end

  defp end_state(profile, key) do
    mix = Profile.get(profile, ["commands", "end_states"])

    weights = %{
      verified: mix["verified"],
      verification_failed: mix["verification_failed"],
      expired: mix["expired_unreleased"],
      canceled: mix["canceled"]
    }

    Hash.pick(weights, Hash.unit(profile.seed, [:end_state | key]))
  end

  defp outcome(%{group: group, end_state: end_state} = m) do
    if group.awaiting? or end_state in [:expired, :canceled],
      do: {unreleased(m), []},
      else: release(m)
  end

  defp unreleased(%{group: %{awaiting?: true}}), do: :awaiting
  defp unreleased(%{end_state: :canceled}), do: :canceled

  defp unreleased(%{end_state: :expired, ctx: ctx, expires_at: expires_at}) do
    if NaiveDateTime.compare(expires_at, ctx.history_end) == :lt, do: :expired, else: :queued
  end

  # The next flown pass(es) of the craft after the request is enqueued.
  defp release(%{profile: profile, ctx: ctx, key: key, expires_at: expires_at} = m) do
    case flown_after(m) do
      [] ->
        if NaiveDateTime.compare(expires_at, ctx.history_end) == :lt,
          do: {:expired, []},
          else: {:queued, []}

      [first | rest] ->
        failed? =
          rest != [] and
            Hash.unit(profile.seed, [:retry | key]) < Profile.get(profile, ["commands", "retry"])

        # The product never writes an attempt after a failed one: a failed release cancels the
        # request and its queue entry (`ReleaseStore.mark_failed`, QA-6201), so the request ends
        # there with the one failed attempt. BUG-R144-1: the recipe used to add a second, released
        # attempt, a state the product cannot reach.
        if failed?,
          do: {:release_failed, [attempt(m, first, :release_failed, 0)]},
          else: {:released, [attempt(m, first, :released, 0)]}
    end
  end

  defp flown_after(%{
         profile: profile,
         ctx: ctx,
         craft_index: craft_index,
         at: at,
         expires_at: expires_at
       }) do
    day = max(div(NaiveDateTime.diff(at, ctx.anchor), 86_400), 0)

    for d <- day..min(day + 1, profile.days - 1),
        pass <- Passes.day_passes(profile, ctx.anchor, craft_index, d, length(ctx.stations)),
        pass.actual_aos != nil,
        NaiveDateTime.compare(pass.actual_aos, NaiveDateTime.add(at, 60, :second)) == :gt,
        NaiveDateTime.compare(pass.actual_los, ctx.history_end) == :lt,
        NaiveDateTime.compare(pass.actual_aos, expires_at) == :lt,
        do: pass
  end

  defp attempt(m, pass, state, n) do
    ids = ContactRows.ids(m.profile, pass)
    attempted_at = NaiveDateTime.add(pass.actual_aos, 20 + m.serial * 3, :second)
    released_at = NaiveDateTime.add(attempted_at, 2, :second)
    verification = if state == :released, do: verification(m.end_state)

    row = %{
      command_release_attempt_id: Hash.id("command_release_attempt", m.profile.seed, [n | m.key]),
      organization_id: m.ctx.organization_id,
      mission_id: m.ctx.mission_id,
      command_queue_entry_id: m.entry_id,
      command_request_id: m.request_id,
      source_endpoint_ref: m.craft["endpoint"],
      realized_contact_id: ids.realized,
      mission_model_revision_id: m.ctx.mission_model_revision_id,
      command_id: m.command["id"],
      command_name: m.command["name"],
      opcode_document: Doc.wrap(%{}),
      lifecycle_state: Atom.to_string(state),
      failure_reason: if(state == :release_failed, do: "uplink not ready"),
      released_by_document: Doc.wrap(%{"kind" => "system"}),
      attempted_at: attempted_at,
      released_at: if(state == :released, do: released_at),
      metadata_document: Doc.wrap(%{"aged" => true}),
      inserted_at: attempted_at,
      updated_at: released_at,
      verification_state: if(verification, do: Atom.to_string(verification)),
      resolution_evidence: Doc.wrap(%{})
    }

    %{
      row: row,
      state: state,
      verification: verification,
      attempted_at: attempted_at,
      released_at: released_at
    }
  end

  defp verification(:verified), do: :satisfied
  defp verification(:verification_failed), do: :failed

  defp request_row(m) do
    {state, verification} = request_state(m.outcome, m.attempts)
    operator = m.group.operator

    %{
      command_request_id: m.request_id,
      organization_id: m.ctx.organization_id,
      mission_id: m.ctx.mission_id,
      source_endpoint_ref: m.craft["endpoint"],
      mission_model_revision_id: m.ctx.mission_model_revision_id,
      command_id: m.command["id"],
      command_name: m.command["name"],
      command_display_name: m.command["display_name"],
      lifecycle_state: state,
      priority: 3,
      not_before: nil,
      expires_at: m.expires_at,
      requested_by_document:
        Doc.wrap(%{
          "actor_kind" => "user",
          "user_id" => operator["id"],
          "display_name" => operator["name"]
        }),
      argument_values_document: Doc.wrap(%{}),
      resolved_argument_values_document: Doc.wrap(%{}),
      significance: "routine",
      critical: false,
      hazardous: false,
      opcode_document: Doc.wrap(%{}),
      requested_at: m.group.requested_at,
      metadata_document: Doc.wrap(%{"aged" => true}),
      inserted_at: m.group.requested_at,
      updated_at: m.at,
      verification_state: verification,
      command_group_id: m.group.id,
      group_target_index: m.index,
      group_position: m.serial
    }
  end

  defp request_state(:released, attempts) do
    final = List.last(attempts)
    {"released", final.verification && Atom.to_string(final.verification)}
  end

  defp request_state(:queued, _attempts), do: {"queued", nil}
  defp request_state(:awaiting, _attempts), do: {"approval_pending", nil}
  defp request_state(_ended, _attempts), do: {"canceled", nil}

  defp queue_row(m) do
    state =
      case m.outcome do
        :released -> "released"
        outcome when outcome in [:queued, :awaiting] -> "pending"
        _canceled -> "canceled"
      end

    %{
      command_queue_entry_id: m.entry_id,
      organization_id: m.ctx.organization_id,
      mission_id: m.ctx.mission_id,
      command_request_id: m.request_id,
      source_endpoint_ref: m.craft["endpoint"],
      queue_lane_key: m.craft["endpoint"],
      priority: 3,
      queue_sequence: m.group.day * 1000 + m.serial,
      not_before: nil,
      expires_at: m.expires_at,
      lifecycle_state: state,
      enqueued_by_document: Doc.wrap(%{"kind" => "system"}),
      enqueued_at: m.at,
      metadata_document: Doc.wrap(%{"aged" => true}),
      inserted_at: m.at,
      updated_at: m.at,
      active_release_attempt_id:
        m.attempts |> List.last() |> then(&(&1 && &1.row.command_release_attempt_id))
    }
  end

  defp verifier_rows(_m, %{state: :release_failed}), do: []

  defp verifier_rows(m, attempt) do
    names = Map.fetch!(@verifiers, m.command["name"])
    failing = if attempt.verification in [:failed, :timed_out], do: length(names) - 1

    for {name, i} <- Enum.with_index(names) do
      state = verifier_state(attempt.verification, failing, i)
      matched? = state == "satisfied"
      matched = NaiveDateTime.add(attempt.released_at, 5 + i * 4, :second)
      attempt_id = attempt.row.command_release_attempt_id

      %{
        command_verifier_instance_id:
          Hash.id("command_verifier_instance", m.profile.seed, [attempt_id, i]),
        organization_id: m.ctx.organization_id,
        mission_id: m.ctx.mission_id,
        command_request_id: m.request_id,
        command_release_attempt_id: attempt_id,
        source_endpoint_ref: m.craft["endpoint"],
        mission_model_revision_id: m.ctx.mission_model_revision_id,
        command_id: m.command["id"],
        command_name: m.command["name"],
        verifier_id: "verifier:#{m.command["name"]}:#{i}",
        verifier_name: name,
        phase: if(i == 0, do: "start", else: "completion"),
        severity: "error",
        success_criteria_document: Doc.wrap(%{}),
        failure_criteria_document: Doc.wrap(%{}),
        timeout_at: NaiveDateTime.add(attempt.released_at, 60, :second),
        lifecycle_state: state,
        matched_record_id: if(matched?, do: Hash.id("evidence", m.profile.seed, [attempt_id, i])),
        matched_at: if(matched?, do: matched),
        failure_reason: if(state in ["failed", "timed_out"], do: "criteria not met"),
        metadata_document: Doc.wrap(%{"aged" => true}),
        inserted_at: attempt.released_at,
        updated_at: matched,
        matched_record_kind: if(matched?, do: "transport_signal")
      }
    end
  end

  # The last verifier carries the failure; the ones after a failure are still pending.
  defp verifier_state(verification, failing, i) when verification in [:failed, :timed_out] do
    cond do
      i == failing -> Atom.to_string(verification)
      i > failing -> "pending"
      true -> "satisfied"
    end
  end

  defp verifier_state(_verification, _failing, _i), do: "satisfied"
end
