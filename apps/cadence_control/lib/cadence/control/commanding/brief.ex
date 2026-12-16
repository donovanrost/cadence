defmodule Cadence.Control.Commanding.Brief do
  @moduledoc """
  The A1 brief (Approve "What changes"), read for a command group's targets in one request: for
  each stack position and each target of a page, each argument with the value it sets and that
  argument's **current value** on the request's spacecraft, plus the same command's prior requests
  to the same target.

  An argument's current value comes only from the catalog's link (domain): a command
  `state_effect` with `operation: :set` whose `argument_id` is that argument; its
  `target_ref` is the telemetry point. That point's latest value is read **for the request's
  spacecraft only** (#38: never mission-wide). Without such an effect the brief says so
  (`current: null, current_basis: "none"`); nothing is inferred from verifiers or names.

  The read costs the same number of queries for one target or for a hundred: members, endpoints,
  command bases (one per distinct revision and command), point names (one per revision), current
  values (one read for every spacecraft and point asked), prior requests (one windowed query),
  release attempts and realized contacts (one each).

  Scope: the caller must be allowed to operate the mission (`ManagementCommanding.authorize/2`,
  fresh per call), and the group is looked up under the scope's organization and the path's
  mission, so a group of another organization or mission reads as not found.
  """

  alias Cadence.Control.Commanding
  alias Cadence.Control.Commanding.Groups.GroupStore
  alias Cadence.Control.Commanding.ReleaseTargetGuard
  alias Cadence.Control.Commanding.RequestBasis
  alias Cadence.Control.Schedule
  alias Cadence.Data.Telemetry.Contracts.LatestProjectionOrder
  alias Cadence.Data.TelemetryQuery
  alias Cadence.Management.Commanding, as: ManagementCommanding
  alias Cadence.Management.FleetDirectory
  alias Cadence.Management.MissionModels
  alias Cadence.Platform.Auth.Contracts.Scope

  @prior_limit 5
  @default_targets 40
  @max_targets 100

  # todo(authz): Cedar should decide who may see a request's brief (today: anyone who may review
  # the mission's requests, :operate_mission since #62).
  @doc """
  The briefs of a page of a group's targets, by stack position. Options: `:offset` (targets to
  skip, default 0), `:limit` (default #{@default_targets}, at most #{@max_targets}) and `:positions`
  (stack positions wanted; default all). `targets.next_offset` is the offset of the next page, or
  nil on the last.
  """
  @spec for_group(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, map()} | {:error, :forbidden | :command_group_not_found}
  def for_group(%Scope{} = scope, mission_id, group_id, opts \\ []) do
    organization_id = scope.organization_id

    with {:ok, _fresh, _} <- ManagementCommanding.authorize(scope, mission_id),
         {:ok, group} <- GroupStore.fetch(organization_id, mission_id, group_id) do
      offset = max(Keyword.get(opts, :offset, 0), 0)
      limit = opts |> Keyword.get(:limit, @default_targets) |> min(@max_targets) |> max(1)
      indexes = group.targets |> Enum.map(& &1["index"]) |> Enum.sort()
      page = indexes |> Enum.drop(offset) |> Enum.take(limit)
      positions = Keyword.get(opts, :positions)

      members = GroupStore.members_at(organization_id, mission_id, group_id, page, positions)

      {:ok,
       %{
         positions: positions_of(read(organization_id, mission_id, members)),
         targets: %{
           total: length(indexes),
           offset: offset,
           limit: limit,
           next_offset: if(offset + limit < length(indexes), do: offset + limit)
         }
       }}
    else
      {:error, :unavailable} -> {:error, :forbidden}
      _missing -> {:error, :command_group_not_found}
    end
  end

  defp positions_of(briefs) do
    briefs
    |> Enum.group_by(& &1.position)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {position, at} -> %{position: position, briefs: at} end)
  end

  defp read(_organization_id, _mission_id, []), do: []

  defp read(organization_id, mission_id, members) do
    refs = members |> Enum.map(& &1.source_endpoint_ref) |> Enum.uniq()

    spacecraft =
      FleetDirectory.spacecraft_ids_of_source_endpoints(organization_id, mission_id, refs)

    bases =
      RequestBasis.resolve_keyed(
        organization_id,
        mission_id,
        Enum.reject(members, &(&1.lifecycle_state == :rejected))
      )

    definitions = Map.new(bases, fn {key, result} -> {key, definition_of(result)} end)
    current = load_current(organization_id, mission_id, members, definitions, spacecraft)
    priors = priors(organization_id, mission_id, members, spacecraft)

    Enum.map(members, fn request ->
      spacecraft_id = Map.get(spacecraft, request.source_endpoint_ref)
      definition = Map.get(definitions, {request.mission_model_revision_id, request.command_id})

      %{
        command_request_id: request.command_request_id,
        command_id: request.command_id,
        position: request.group_slot.position,
        spacecraft_id: spacecraft_id,
        arguments: arguments(request, definition, current, spacecraft_id),
        prior_requests: Map.get(priors, request.command_request_id, [])
      }
    end)
  end

  defp definition_of({:ok, %{runtime_definition: definition}}), do: definition
  defp definition_of(_not_active), do: nil

  defp arguments(request, definition, current, spacecraft_id) do
    values = request.resolved_argument_values || %{}

    case definition do
      nil ->
        # The request's revision isn't active, so its catalog link can't be read: the values it
        # sets, with no current value (same keys as describe/3).
        Enum.map(values, fn {name, value} ->
          %{
            argument_id: nil,
            name: name,
            value_json: json(value),
            current: nil,
            current_basis: "unavailable"
          }
        end)

      definition ->
        describe(definition, values, fn point_id ->
          current_of(current, request.mission_model_revision_id, spacecraft_id, point_id)
        end)
    end
  end

  @doc false
  # Each argument with the value it sets and, when a "set" state effect links it to a telemetry
  # point, that point's current value from `current_fun.(point_id)` (unit-testable).
  @spec describe(struct(), map(), (binary() -> map())) :: [map()]
  def describe(definition, values, current_fun) do
    Enum.map(definition.argument_specs, fn spec ->
      effect = setting_effect(definition.state_effects, spec)

      %{
        argument_id: spec.argument_id,
        name: spec.name,
        value_json: json(Map.get(values, spec.name, Map.get(values, spec.argument_id))),
        current: effect && current_fun.(effect.target_ref),
        current_basis: if(effect, do: "state_effect", else: "none")
      }
    end)
  end

  # The effect that sets this argument's telemetry point (not increments etc.).
  defp setting_effect(effects, spec) do
    Enum.find(effects || [], fn effect ->
      to_string(effect.operation) == "set" and is_binary(effect.target_ref) and
        refers_to?(effect.argument_id, spec)
    end)
  end

  defp refers_to?(ref, spec) when is_binary(ref),
    do: ref == spec.argument_id or String.ends_with?(ref, "/arguments/" <> to_string(spec.name))

  defp refers_to?(_ref, _spec), do: false

  # The point values the page's arguments link to, in one read: `%{{spacecraft_id, point_id} =>
  # newest sample}`, and each revision's point names, one read per revision.
  defp load_current(organization_id, mission_id, members, definitions, spacecraft) do
    points_by_revision =
      members
      |> Enum.uniq_by(&{&1.mission_model_revision_id, &1.command_id})
      |> Enum.group_by(& &1.mission_model_revision_id, fn member ->
        member
        |> then(&Map.get(definitions, {&1.mission_model_revision_id, &1.command_id}))
        |> set_points()
      end)
      |> Map.new(fn {revision, lists} -> {revision, lists |> List.flatten() |> Enum.uniq()} end)

    point_ids = points_by_revision |> Map.values() |> List.flatten() |> Enum.uniq()
    spacecraft_ids = spacecraft |> Map.values() |> Enum.uniq()

    %{
      names:
        Map.new(points_by_revision, fn {revision, ids} ->
          {revision, point_names(organization_id, mission_id, revision, ids)}
        end),
      samples: newest_samples(mission_id, point_ids, spacecraft_ids)
    }
  end

  defp set_points(nil), do: []

  defp set_points(definition) do
    for effect <- definition.state_effects || [],
        to_string(effect.operation) == "set" and is_binary(effect.target_ref),
        do: effect.target_ref
  end

  defp newest_samples(_mission_id, [], _spacecraft_ids), do: %{}
  defp newest_samples(_mission_id, _point_ids, []), do: %{}

  defp newest_samples(mission_id, point_ids, spacecraft_ids) do
    mission_id
    |> TelemetryQuery.latest_values_for_mission(
      point_ids: point_ids,
      spacecraft_ids: spacecraft_ids
    )
    |> Enum.reduce(%{}, &keep_newest/2)
  end

  defp keep_newest(sample, acc) do
    Map.update(acc, {sample.spacecraft_id, sample.point_id}, sample, &newer_of(sample, &1))
  end

  defp newer_of(sample, held),
    do: if(LatestProjectionOrder.newer?(sample, held, :sample_id), do: sample, else: held)

  # `point_id` is the effect's target_ref: the parameter's semantic id (current values are keyed
  # by it), shown by its qualified name.
  defp current_of(current, revision_id, spacecraft_id, point_id) do
    point = get_in(current.names, [revision_id, point_id]) || point_id

    case spacecraft_id && Map.get(current.samples, {spacecraft_id, point_id}) do
      %{} = sample ->
        %{
          point: point,
          value_json: json(sample_value(sample)),
          at: sample.generation_time || sample.receipt_time,
          reason: nil
        }

      _none ->
        %{
          point: point,
          value_json: nil,
          at: nil,
          reason: if(spacecraft_id, do: "no_sample", else: "no_target_spacecraft")
        }
    end
  end

  # An engineering value of `false` is a value; only a missing one falls back to raw.
  defp sample_value(%{engineering_value: nil} = sample), do: sample.raw_value
  defp sample_value(sample), do: sample.engineering_value

  # (3) Through the domain's declaration read, so the storage shape stays the domain's.
  defp point_names(_organization_id, _mission_id, _revision_id, []), do: %{}

  defp point_names(organization_id, mission_id, revision_id, point_ids) do
    case MissionModels.declarations(organization_id, mission_id, revision_id, point_ids) do
      {:ok, declarations} ->
        for {id, %{"qualified_name" => name}} <- declarations,
            is_binary(name),
            into: %{},
            do: {id, name}

      _none ->
        %{}
    end
  end

  # Each member's same-command requests to its own target, newest first, five at most, excluding
  # itself: `%{command_request_id => [prior]}`. One windowed query for the page.
  defp priors(organization_id, mission_id, members, spacecraft) do
    refs = members |> Enum.map(& &1.source_endpoint_ref) |> Enum.uniq()
    commands = members |> Enum.map(& &1.command_id) |> Enum.uniq()

    newest =
      Commanding.newest_command_requests_by_pair(
        organization_id,
        mission_id,
        refs,
        commands,
        @prior_limit + 1
      )

    per_member =
      Map.new(members, fn member ->
        others =
          newest
          |> Map.get({member.source_endpoint_ref, member.command_id}, [])
          |> Enum.reject(&(&1.command_request_id == member.command_request_id))
          |> Enum.take(@prior_limit)

        {member.command_request_id, others}
      end)

    reached = reached(organization_id, mission_id, members, per_member, spacecraft)

    Map.new(per_member, fn {id, others} ->
      {id,
       Enum.map(others, fn prior ->
         %{
           command_request_id: prior.command_request_id,
           command_group_id: prior.command_group_id,
           arguments_json: json(prior.resolved_argument_values || %{}),
           state: prior.lifecycle_state,
           requested_at: prior.requested_at,
           requested_by: requester(prior.requested_by),
           reached_target: Map.get(reached, {id, prior.command_request_id})
         }
       end)}
    end)
  end

  # Whether a prior request's latest *released* attempt went over a contact serving only the
  # member's target (#38's check, ReleaseTargetGuard): a request that radiated on another
  # spacecraft didn't set this one. nil: nothing released (never sent, refused, failed or
  # uncertain). `%{{member_request_id, prior_request_id} => boolean}`; nil entries are absent.
  defp reached(organization_id, mission_id, members, per_member, spacecraft) do
    prior_ids = per_member |> Map.values() |> List.flatten() |> Enum.map(& &1.command_request_id)

    # Only an attempt that released sent anything: a refused or failed one (e.g. the #38 guard)
    # didn't, and an uncertain one is unknown (api-ops review).
    released =
      if prior_ids == [],
        do: %{},
        else:
          organization_id
          |> Commanding.list_command_release_attempts(mission_id,
            command_request_ids: prior_ids,
            lifecycle_state: :released
          )
          |> Enum.group_by(& &1.command_request_id)
          |> Map.new(fn {id, attempts} -> {id, List.last(attempts)} end)

    contacts =
      Schedule.fetch_realized_contacts(
        organization_id,
        mission_id,
        released |> Map.values() |> Enum.map(& &1.realized_contact_id)
      )

    owners =
      ReleaseTargetGuard.owners(
        organization_id,
        mission_id,
        contacts |> Map.values() |> Enum.flat_map(& &1.source_endpoint_refs)
      )

    for member <- members,
        target = Map.get(spacecraft, member.source_endpoint_ref),
        not is_nil(target),
        prior <- Map.fetch!(per_member, member.command_request_id),
        attempt = Map.get(released, prior.command_request_id),
        not is_nil(attempt),
        into: %{} do
      reached? =
        case Map.fetch(contacts, attempt.realized_contact_id) do
          {:ok, contact} -> ReleaseTargetGuard.contact_owned(target, contact, owners) == :ok
          :error -> false
        end

      {{member.command_request_id, prior.command_request_id}, reached?}
    end
  end

  defp requester(%{} = doc),
    do: %{
      kind: doc["kind"] || doc["actor_kind"],
      id: doc["id"] || doc["user_id"],
      name: doc["name"]
    }

  defp requester(_none), do: nil

  # Values travel as JSON text so 64-bit integers survive JavaScript (commanding.md).
  defp json(nil), do: nil
  defp json(value), do: Jason.encode!(value)
end
