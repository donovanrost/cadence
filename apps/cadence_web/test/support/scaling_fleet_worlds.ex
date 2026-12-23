defmodule CadenceWeb.ScalingFleetWorlds do
  @moduledoc """
  The world the fleet's attention sources are measured in (R44: QA-2102, QA-2105, QA-2107): a
  mission with `spacecraft` spacecraft on an active generation, where

  - `@withdrawn` of them run a revision whose approval was withdrawn and the rest run an approved
    one (the common case, with a few open withdrawals);
  - `history` activation executions (applied ones, a failure each fourth that a later success
    superseded, and one open failure now), so the source finds one stuck apply;
  - an open change set with `history` staged changes of one op each, the oldest staged 25 hours ago.

  A world is `ScalingWorlds.mission/1` plus `:withdrawn_revision`, `:approved_revision`,
  `:withdrawn_ids`, `:scope` and `:change_set_id`.
  """

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.CompositionFixtures
  alias Cadence.Fleet.ActivationGenerations.{ActiveBindingSetRow, BindingSetActivationRow}
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.ModelPromotion.Withdrawal
  alias Cadence.Fleet.Snapshot
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @withdrawn 3
  @hour 3_600

  @doc "A world of `opts[:spacecraft]` spacecraft and `opts[:history]` executions and staged changes."
  @spec staging(keyword()) :: map()
  def staging(opts) do
    history = Keyword.get(opts, :history, 4)
    world = ScalingWorlds.mission(spacecraft: Keyword.fetch!(opts, :spacecraft))
    org = world.org.organization_id
    mission = world.mission.mission_id

    withdrawn = withdrawn_revision!(org, mission)
    approved = revision!(org, mission, "Rev 2")

    {withdrawn_ids, rest} =
      world.spacecraft |> Enum.map(& &1.spacecraft_id) |> Enum.split(@withdrawn)

    entries =
      Map.new(Enum.zip(world.spacecraft, world.endpoints), fn {craft, endpoint} ->
        revision = if craft.spacecraft_id in rest, do: approved, else: withdrawn
        {craft.spacecraft_id, entry(revision, endpoint)}
      end)

    activate!(org, mission, entries)
    insert_executions!(org, mission, history)

    Map.merge(world, %{
      withdrawn_revision: withdrawn.mission_model_revision_id,
      approved_revision: approved.mission_model_revision_id,
      withdrawn_ids: withdrawn_ids,
      scope: Fixtures.user_scope(org, "viewer"),
      change_set_id: insert_change_set!(org, mission, history)
    })
  end

  defp revision!(org, mission, label) do
    revision = Fixtures.persist_imported_revision!(org, mission, revision_label: label)
    CompositionFixtures.approve!(revision.mission_model_revision_id)
    revision
  end

  defp withdrawn_revision!(org, mission) do
    revision = revision!(org, mission, "Rev 1")
    scope = Fixtures.user_scope(org, "admin")

    {:ok, _} =
      Withdrawal.withdraw(scope, mission, revision.mission_model_revision_id, "Limits were wrong")

    revision
  end

  defp entry(revision, endpoint) do
    id = revision.catalog_revision_id

    document =
      Map.merge(ConfigurationInput.empty(), %{
        "catalog_revision_id" => id,
        "commanding_enabled" => false
      })

    %{
      "configuration_revision_id" => "configuration-" <> id,
      "configuration_version" => 1,
      "catalog_revision_id" => id,
      "commanding_enabled" => false,
      "document" => document,
      "mission_model" => %{
        "revision_id" => revision.mission_model_revision_id,
        "content_sha256" => "abc",
        "plans" => %{}
      },
      "source_endpoint_ids" => [endpoint],
      "telemetry_capability_ids" => []
    }
  end

  # The activation is inserted as it is stored: admission is not what the sources read.
  defp activate!(org, mission, entries) do
    set =
      BindingSet.new(%{
        organization_id: org,
        mission_id: mission,
        binding_set_id: "set",
        version: 1,
        capability_instances: [],
        rules: []
      })

    {:ok, _} = Governance.persist_binding_set(org, set)
    {:ok, read} = Governance.fetch_binding_set(org, mission, "set", 1)
    {:ok, fleet} = Snapshot.store(mission, entries)

    %{
      organization_id: org,
      mission_id: mission,
      binding_set_id: "set",
      binding_set_version: 1,
      binding_set_content_sha256: BindingSet.content_sha256(read),
      activated_at: DateTime.utc_now(),
      generation: 1,
      metadata: Snapshot.metadata(fleet, %{})
    }
    |> BindingSetActivation.new()
    |> tap(&(&1 |> BindingSetActivationRow.changeset() |> Repo.insert!()))
    |> tap(&(&1 |> ActiveBindingSetRow.changeset() |> Repo.insert!()))
  end

  # `history` applied executions, a failed one before every fourth success (superseded by it), and
  # one failure that started last: the open problem.
  defp insert_executions!(org, mission, history) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    at = fn i -> DateTime.add(now, -(history + 3 - i) * @hour) end

    rows =
      for i <- 1..history, row <- executions(i, at.(i), rem(i, 4) == 0), do: row

    rows = rows ++ [{"open", :failed, DateTime.add(now, -60)}]

    requests =
      for {key, _status, started} <- rows,
          do: %{
            activation_request_id: "activation_request:#{mission}:#{key}",
            organization_id: org,
            mission_id: mission,
            binding_set_id: "set",
            binding_set_version: 1,
            binding_set_content_sha256: "abc",
            change_class: "mission_data_plane",
            state: "approved",
            requester_actor_kind: "user",
            requester_actor_id: "user-1",
            requester_actor_document: %{},
            policy_document: %{},
            requested_at: started,
            decided_at: started,
            metadata: %{},
            inserted_at: started,
            updated_at: started
          }

    executions =
      for {key, status, started} <- rows,
          do: %{
            activation_execution_id: "activation_execution:#{mission}:#{key}",
            activation_request_id: "activation_request:#{mission}:#{key}",
            organization_id: org,
            mission_id: mission,
            status: Atom.to_string(status),
            executor_actor_document: %{},
            binding_set_content_sha256: "abc",
            error_document: if(status == :failed, do: %{"code" => "apply_failed"}, else: %{}),
            started_at: started,
            completed_at: if(status == :in_progress, do: nil, else: DateTime.add(started, 60)),
            inserted_at: started,
            updated_at: started
          }

    Repo.insert_all("activation_requests", requests, prefix: "fleet")
    Repo.insert_all("activation_executions", executions, prefix: "fleet")
    :ok
  end

  defp executions(i, started, failed_first?) do
    success = {"ok-#{i}", :succeeded, started}

    if failed_first?,
      do: [{"failed-#{i}", :failed, DateTime.add(started, -@hour + 120)}, success],
      else: [success]
  end

  defp insert_change_set!(org, mission, history) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    set_id = "change_set:#{mission}"
    author = %{"kind" => "user", "id" => "user-1", "name" => "Mira K."}

    Repo.insert_all(
      "mission_config_change_sets",
      [
        %{
          change_set_id: set_id,
          organization_id: org,
          mission_id: mission,
          state: "open",
          lane: "configuration",
          version: 1,
          base_revision_number: 1,
          opened_by: author,
          opened_at: DateTime.add(now, -26 * @hour),
          inserted_at: now,
          updated_at: now
        }
      ],
      prefix: "fleet"
    )

    changes =
      for i <- 1..history,
          do: %{
            change_id: "change:#{mission}:#{i}",
            change_set_id: set_id,
            organization_id: org,
            mission_id: mission,
            author: author,
            author_key: "user:user-1",
            staged_at: DateTime.add(now, -(25 * @hour) + i),
            summary: "Change #{i}",
            source: %{},
            state: "staged",
            position: i,
            inserted_at: now,
            updated_at: now
          }

    ops =
      for i <- 1..history,
          do: %{
            op_id: "op:#{mission}:#{i}",
            change_id: "change:#{mission}:#{i}",
            change_set_id: set_id,
            organization_id: org,
            mission_id: mission,
            position: 1,
            kind: "spacecraft",
            entity_id: "sc-#{i}",
            action: "update",
            payload: %{"display_name" => "SC #{i}"},
            base: %{},
            touched_paths: ["display_name"]
          }

    Repo.insert_all("mission_config_changes", changes, prefix: "fleet")
    Repo.insert_all("mission_config_ops", ops, prefix: "fleet")
    set_id
  end
end
