defmodule Cadence.Commanding.CommandGroups.Validation do
  @moduledoc """
  Validates a command-group draft without the activation lock
  (docs/apogee/domain/group-requests-q5.md): resolve each target, run the exact
  authoring validation for every (target, command) member against one
  command-catalog snapshot, evaluate the two-person policy, and compute a
  **digest** over the snapshot identity plus the validated member payloads.

  Preflight shows the digest; submit re-validates, requires the same digest,
  then re-checks the snapshot token under the lock and inserts in bulk. A
  draft is:

      %{targets: [%{spacecraft_id, source_endpoint_id: nil | id}],
        commands: [%{command_id, argument_values, per_target?: %{spacecraft_id => values}}],
        not_before, expires_at, priority}
  """

  alias Cadence.Commanding.Queue.ActiveBasis
  alias Cadence.Commanding.Requests, as: ManagementCommanding
  alias Cadence.Commanding.Requests.Contracts.{AuthoringIdentity, CommandPolicy, CommandRequest}
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Platform.Repo

  # A guard for one request and one transaction, not a product limit (#795). Preflight and submit
  # validate every member in one transaction, at about 0.2 ms (preflight) and 0.3 ms (submit) a
  # member; the scale test (`group_size_scale_test.exs`) measured 5,000 targets x 4 commands
  # (20,000 members) at 3.3 s and 6 s, and 500 x 16 at 1.7 s and 2.7 s. 20,000 members leaves
  # more than 2x headroom under the 15 s transaction timeout. A deployment sets
  # `config :cadence_commanding, :command_group_bounds`; past about 50,000 members it also needs the Repo's
  # transaction timeout raised.
  @default_bounds %{max_targets: 5_000, max_commands: 16, max_members: 20_000}
  @payload_keys [
    :source_endpoint_ref,
    :command_id,
    :argument_values,
    :resolved_argument_values,
    :significance,
    :critical,
    :hazardous,
    :release_policy_hint,
    :priority,
    :not_before,
    :expires_at
  ]

  @doc "Group size bounds (`config :cadence_commanding, :command_group_bounds`)."
  @spec bounds() :: map()
  def bounds,
    do:
      Map.merge(
        @default_bounds,
        Map.new(Application.get_env(:cadence_commanding, :command_group_bounds, []))
      )

  @spec validate(binary(), binary(), map(), map()) :: {:ok, map()} | {:error, term()}
  def validate(organization_id, mission_id, requested_by, draft) do
    with :ok <- check_size(draft) do
      Repo.transaction(fn -> in_snapshot(organization_id, mission_id, requested_by, draft) end)
    end
  end

  defp in_snapshot(organization_id, mission_id, requested_by, draft) do
    case ActiveBasis.command_catalog_snapshot(organization_id, mission_id) do
      {:ok, snapshot} -> evaluate(organization_id, mission_id, requested_by, draft, snapshot)
      {:error, reason} -> Repo.rollback({:command_catalog_not_active, reason})
    end
  end

  @doc "Size check alone, so preflight can show the bounds without validating."
  @spec check_size(map()) :: :ok | {:error, {:command_group_too_large, map()}}
  def check_size(draft) do
    bounds = bounds()
    n = length(draft.targets)
    k = length(draft.commands)

    if n in 1..bounds.max_targets and k in 1..bounds.max_commands and n * k <= bounds.max_members,
      do: :ok,
      else: {:error, {:command_group_too_large, Map.merge(bounds, %{targets: n, commands: k})}}
  end

  defp evaluate(org, mission, requested_by, draft, snapshot) do
    now = DateTime.utc_now()
    endpoints = endpoints_of_targets(org, mission, draft.targets)

    resolved =
      draft.targets
      |> Enum.with_index()
      |> Enum.map(fn {target, index} -> resolve_target(target, index, endpoints) end)

    {members, catalog_failures} =
      validate_members(resolved, draft, org, mission, requested_by, now, snapshot)

    commands = policy_commands(draft.commands, members, snapshot)

    policy =
      CommandPolicy.evaluate(commands, length(draft.targets),
        fleet_reach_threshold: ManagementCommanding.fleet_reach_threshold()
      )

    %{
      snapshot: %{
        activation_id: snapshot.activation_id,
        generation: snapshot.generation,
        token: snapshot.token
      },
      targets: Enum.map(resolved, &Map.delete(&1, :endpoint)),
      identity_failures:
        Enum.filter(resolved, & &1.failure)
        |> Enum.map(&Map.take(&1, [:index, :spacecraft_id, :failure, :failure_detail])),
      catalog_failures: catalog_failures,
      commands: commands,
      members: members,
      policy: policy,
      valid?: Enum.all?(resolved, &is_nil(&1.failure)) and catalog_failures == [],
      digest: digest(snapshot, members)
    }
  end

  # Only the targets' endpoints, in one statement, however large the fleet.
  defp endpoints_of_targets(org, mission, targets) do
    ids = targets |> Enum.map(& &1.spacecraft_id) |> Enum.uniq()
    SourceEndpoints.list_source_endpoints_for_spacecrafts(org, mission, ids)
  end

  # A target the caller already resolved to a NO-GO (Comms.UplinkResolution) keeps that reason.
  defp resolve_target(%{spacecraft_id: id, failure: failure} = target, index, _endpoints)
       when not is_nil(failure) do
    %{
      index: index,
      spacecraft_id: id,
      source_endpoint_id: nil,
      scid: nil,
      name: nil,
      endpoint: nil,
      failure: failure,
      failure_detail: Map.get(target, :failure_detail, []),
      resolution: nil
    }
  end

  defp resolve_target(%{spacecraft_id: id} = target, index, endpoints) do
    {endpoint, failure} =
      choose_endpoint(Map.get(endpoints, id, []), Map.get(target, :source_endpoint_id))

    %{
      index: index,
      spacecraft_id: id,
      source_endpoint_id: endpoint && endpoint.source_endpoint_id,
      scid: endpoint && endpoint.scid,
      name: endpoint && endpoint.display_name,
      endpoint: endpoint,
      failure: failure || missing_scid(endpoint),
      failure_detail: [],
      resolution: Map.get(target, :resolution)
    }
  end

  defp choose_endpoint(candidates, nil) do
    case candidates do
      [] -> {nil, :no_source_endpoint}
      [endpoint] -> {endpoint, nil}
      _many -> {nil, :ambiguous_source_endpoint}
    end
  end

  defp choose_endpoint(candidates, wanted),
    do:
      pick(Enum.find(candidates, &(&1.source_endpoint_id == wanted)), :source_endpoint_not_found)

  defp missing_scid(%SourceEndpoint{scid: nil}), do: :missing_scid
  defp missing_scid(_endpoint), do: nil

  defp pick(nil, failure), do: {nil, failure}
  defp pick(%SourceEndpoint{} = endpoint, _failure), do: {endpoint, nil}

  defp validate_members(resolved, draft, org, mission, requested_by, now, snapshot) do
    # The member requests first, so the reads they share (targets, fleet entries, each model's
    # basis) happen once for the whole group (#1041), not once per member.
    pending =
      for %{failure: nil} = target <- resolved,
          {command, position} <- Enum.with_index(draft.commands) do
        {target, command, position,
         member_request(org, mission, target, command, draft, requested_by, now)}
      end

    context =
      ManagementCommanding.prepare_validation(
        Enum.map(pending, &elem(&1, 3)),
        snapshot,
        ActiveBasis.bases_for(snapshot)
      )

    {members, failures, _context} =
      Enum.reduce(pending, {[], [], context}, fn {target, command, position, request},
                                                 {members, failures, context} ->
        case ManagementCommanding.validate_prepared(request, context) do
          {{:ok, enriched, state}, context} ->
            member = %{
              target_index: target.index,
              position: position,
              request: enriched,
              target_token: state.target_token,
              # U51: the target's own pinned verifiers for this command (per-spacecraft basis).
              verifier_plans:
                Enum.filter(
                  state.snapshot.catalog.verifier_plans,
                  &(&1.command_id == enriched.command_id)
                )
            }

            {[member | members], failures, context}

          {{:error, reason}, context} ->
            failure = %{
              target_index: target.index,
              spacecraft_id: target.spacecraft_id,
              position: position,
              command_id: command.command_id,
              reason: reason
            }

            {members, [failure | failures], context}
        end
      end)

    {Enum.reverse(members), Enum.reverse(failures)}
  end

  defp member_request(org, mission, target, command, draft, requested_by, now) do
    CommandRequest.new(%{
      organization_id: org,
      mission_id: mission,
      source_endpoint_ref: target.source_endpoint_id,
      command_id: command.command_id,
      mission_model_revision_id: nil,
      # Compose "Per target": a target's own values override the command's.
      argument_values:
        command
        |> Map.get(:per_target, %{})
        |> Map.get(target.spacecraft_id, Map.get(command, :argument_values, %{})),
      priority: Map.get(draft, :priority, 3),
      not_before: Map.get(draft, :not_before),
      expires_at: Map.get(draft, :expires_at),
      requested_at: now,
      requested_by: requested_by
    })
  end

  # Classification per command: the STRICTEST across its validated members (each target's pinned
  # revision may classify it differently, domain 11-14), otherwise the snapshot's operational
  # binding (so the policy holds even while every target fails).
  @significance_rank %{nil => 0, routine: 1, warning: 2, critical: 3, hazardous: 4}
  @hint_rank %{"confirmation_required" => 1, "approval_required" => 2}

  defp policy_sources(id, members, bindings) do
    case for(%{request: %{command_id: ^id} = request} <- members, do: request) do
      [] -> [Map.get(bindings, id) || %{}]
      requests -> requests
    end
  end

  @doc false
  def policy_commands(commands, members, snapshot) do
    bindings = Map.new(snapshot.catalog.operational_bindings, &{&1.command_id, &1})

    commands
    |> Enum.uniq_by(& &1.command_id)
    |> Enum.map(fn %{command_id: id} ->
      sources = policy_sources(id, members, bindings)

      %{
        command_id: id,
        name: Enum.find_value(sources, &(Map.get(&1, :command_name) || Map.get(&1, :name))),
        significance:
          sources
          |> Enum.map(&Map.get(&1, :significance))
          |> Enum.max_by(&Map.get(@significance_rank, &1, 0), fn -> nil end),
        critical: Enum.any?(sources, &(Map.get(&1, :critical, false) == true)),
        hazardous: Enum.any?(sources, &(Map.get(&1, :hazardous, false) == true)),
        release_policy_hint:
          sources
          |> Enum.map(&Map.get(&1, :release_policy_hint))
          |> Enum.max_by(&Map.get(@hint_rank, &1, 0), fn -> nil end)
      }
    end)
  end

  @doc """
  Digest of the snapshot's token and the validated member payloads (ids and times excluded).

  What a command resolves against is in it (#1107): the token, and each member's command plan
  (`validation_basis.runtime_plan_id`, content-derived), not the generation or the revision it
  happened to be validated on, so a monitoring apply that moves craft to a new head revision with
  the same command plan leaves the digest equal.
  """
  @spec digest(map(), [map()]) :: binary()
  def digest(snapshot, members) do
    payloads =
      Enum.map(members, fn member ->
        {member.target_index, member.position, member.target_token,
         Map.take(member.request, @payload_keys), runtime_plan_id(member.request)}
      end)

    AuthoringIdentity.digest({snapshot.token, payloads})
  end

  defp runtime_plan_id(request),
    do: get_in(request.metadata, ["validation_basis", "runtime_plan_id"])
end
