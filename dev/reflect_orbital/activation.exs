defmodule Cadence.Dev.ReflectOrbital.Activation do
  @moduledoc "Activates and verifies the complete Earendil configuration through the governed APIs."
  alias Cadence.Control.ActivationExecution
  alias Cadence.Control.ActivationGenerations
  alias Cadence.Control.Contacts.ProviderScheduling
  alias Cadence.Control.ModelPromotion.SpacecraftBindings
  alias Cadence.Control.SpacecraftConfiguration.{Active, Review}
  alias Cadence.Dev.ReflectOrbital.Fixture, as: F
  alias Cadence.Management.ActivationPolicy
  alias Cadence.Management.Activations
  alias Cadence.Management.Catalog
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Management.SpacecraftDrafts
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Organizations
  alias Cadence.Reads.Applications.TelemetryDecomConfigs

  alias Cadence.Data.Runtime.Contracts.{MissionRuntimeSpec, SourceRuntimeBases}
  alias Cadence.Data.Runtime.Contracts.PartitionKey
  alias Cadence.Data.Runtime.MissionRuntime

  alias Cadence.Semantics.MissionModelPlanDecoder

  # `expected` is the fleet size from the caller's environment (EARENDIL_SPACECRAFT_COUNT): this
  # runs inside the live node over RPC, which needn't carry that variable.
  def run(single_operator?, expected) do
    unless F.chaos_lab?() or
             Application.get_env(:cadence_web, CadenceWeb.Endpoint, [])[:code_reloader] == true,
           do: raise("Earendil activation requires development mode or the isolated chaos lab")

    scope = scope()
    {:ok, mission} = Missions.fetch_mission(F.organization_id(), F.mission_id())

    {:ok, revision} =
      Catalog.latest_revision(
        F.organization_id(),
        F.mission_id(),
        "catalog-earendil-command-telemetry"
      )

    fleet = SpacecraftStore.list_spacecraft(F.organization_id(), F.mission_id())

    if length(fleet) != expected do
      raise "Earendil has #{length(fleet)} seeded spacecraft, expected #{expected}. " <>
              "Use a fresh worktree stack or run dev/stack reset with the requested fleet size."
    end

    snapshots = Map.new(fleet, &{&1.spacecraft_id, SpacecraftDrafts.snapshot(mission, &1)})

    verify_drafts!(snapshots, revision)

    policy = ActivationPolicy.load(F.organization_id(), F.mission_id())

    if policy.effective["approval_requirement"] != "direct" do
      unless single_operator?,
        do: raise("Independent approval is required; use the normal approval workflow")

      {:ok, _} =
        ActivationPolicy.save(scope, F.mission_id(), policy.token, %{
          "value" => %{"approval_requirement" => "direct"}
        })
    end

    {:ok, active} = Active.load(mission)

    already_active? =
      Enum.all?(snapshots, fn {id, snapshot} ->
        get_in(active.entries, [id, "configuration_revision_id"]) ==
          snapshot.row.configuration_revision_id
      end)

    if already_active? do
      # A killed executor can leave the generation committed before its applied
      # projections and execution receipt are finished. Resume the same approval.
      request_id = active.activation.activation_request_id
      {:ok, execution} = ActivationExecution.fetch_execution(request_id)

      unless execution.status == :succeeded do
        IO.puts("Resuming interrupted fleet activation #{request_id}")
        {:ok, approved} = Activations.fetch_approved(request_id)
        {:ok, execution} = ActivationExecution.execute(approved)
        :succeeded = execution.status
      end
    end

    unless already_active? do
      policy = ActivationPolicy.load(F.organization_id(), F.mission_id())

      # One review covers the whole fleet, however many spacecraft (no batch cap, #734).
      snapshots
      |> Enum.reject(fn {id, snapshot} ->
        get_in(active.entries, [id, "configuration_revision_id"]) ==
          snapshot.row.configuration_revision_id
      end)
      |> Enum.sort()
      |> then(&activate(scope, policy, &1))
    end

    verify(mission, fleet, revision)
  end

  # One review and its execution, with their wall times (#715).
  defp activate(scope, policy, entries) do
    tokens = Map.new(entries, fn {id, snapshot} -> {id, snapshot.token} end)

    {ms, request} =
      :timer.tc(
        fn ->
          {:ok, request} =
            Review.request_many(scope, F.mission_id(), tokens,
              expected_policy_token: policy.token,
              expected_approval_required: false
            )

          request
        end,
        :millisecond
      )

    IO.puts("Review for #{map_size(tokens)} spacecraft prepared in #{ms} ms")

    {ms, execution} =
      :timer.tc(
        fn ->
          {:ok, approved} =
            Activations.fetch_approved(request.activation_request_id)

          {:ok, execution} = ActivationExecution.execute(approved)
          execution
        end,
        :millisecond
      )

    :succeeded = execution.status
    IO.puts("Executed fleet request #{request.activation_request_id} in #{ms} ms")
  end

  defp verify_drafts!(snapshots, revision) do
    Enum.each(snapshots, fn {_id, snapshot} ->
      true = snapshot.row != nil and not snapshot.external_changes
      true = snapshot.document["catalog_revision_id"] == revision.catalog_revision_id
      true = snapshot.document["telemetry_enabled"] and snapshot.document["commanding_enabled"]
      [0, 1, 10, 20, 30, 40, 50, 100, 101, 255] = snapshot.document["handled_apids"]
    end)
  end

  defp verify(mission, fleet, revision) do
    {:ok, active} = Active.load(mission)
    n = length(fleet)
    ^n = map_size(active.entries)
    # The complete fleet specification (500-1,000 spacecraft) can exceed the ordinary five-
    # second observation timeout while a release is recovering the fleet.
    {spec_ms, {:ok, spec}} =
      :timer.tc(
        fn ->
          GenServer.call(MissionRuntime.coordinator_name(F.mission_id()), :active_spec, 600_000)
        end,
        :millisecond
      )

    IO.puts("Runtime :active_spec for #{n} spacecraft answered in #{spec_ms} ms")

    true = spec.generation == active.activation.generation
    # Ten capability instances per spacecraft.
    true = length(spec.binding_set.capability_instances) == 10 * n
    verify_routes(fleet, active.entries)

    {:ok, verified} =
      ActivationGenerations.with_locked_command_basis(
        F.organization_id(),
        F.mission_id(),
        fn activation ->
          Enum.each(fleet, fn craft ->
            source = SourceEndpoints.managed_source_endpoint_id(craft.spacecraft_id)

            {:ok, config} =
              TelemetryDecomConfigs.fetch(
                F.organization_id(),
                F.mission_id(),
                craft.spacecraft_id
              )

            true = config.enabled and config.applied_at != nil
            true = config.applied_binding_set_version == active.binding_set.version
            true = config.catalog_revision_id == revision.catalog_revision_id

            {:ok, partition} =
              MissionRuntimeSpec.for_partition(spec, %PartitionKey{
                affinity: :source_endpoint,
                value: source
              })

            true = partition.mission_model_revision_id == revision.mission_model_revision_id
            {:ok, basis} = SpacecraftBindings.command_basis(activation, source)
            true = basis.mission_model_revision_id == revision.mission_model_revision_id

            {:ok, catalog} =
              MissionModelPlanDecoder.command_authoring_catalog(basis.runtime_plans)

            27 = length(catalog.runtime_definitions)
          end)

          {:ok, length(fleet)}
        end
      )

    %{
      spacecraft: verified,
      generation: spec.generation,
      telemetry_packet_bindings: length(spec.binding_set.capability_instances),
      commands_per_spacecraft: 27,
      catalog_revision_id: revision.catalog_revision_id,
      source_runtime_bases: SourceRuntimeBases.count(spec.source_runtime_bases)
    }
  end

  defp verify_routes(fleet, entries) do
    fleet
    |> Enum.with_index(1)
    |> Enum.each(fn {craft, index} ->
      source = SourceEndpoints.managed_source_endpoint_id(craft.spacecraft_id)

      {:ok, %{routes: routes, findings: []}} =
        ProviderScheduling.list_ready_downlink_routes(
          F.organization_id(),
          F.mission_id(),
          craft.spacecraft_id
        )

      2 = length(routes)
      true = Enum.all?(routes, &(&1.source_endpoint_id == source))

      if rem(index, 100) == 0,
        do:
          IO.puts(
            "Verified decoder and both provider routes for #{index}/#{length(fleet)} spacecraft"
          )
    end)
  end

  defp scope do
    {:ok, user} =
      Accounts.fetch_user_by_email(System.get_env("EARENDIL_DEMO_EMAIL", "admin@example.com"))

    {:ok, organization} = Organizations.fetch_organization(F.organization_id())
    {:ok, membership} = Accounts.fetch_user_membership(user.user_id, F.organization_id())

    Scope.new(%{
      user: user,
      organization: organization,
      organization_membership: membership
    })
  end
end
