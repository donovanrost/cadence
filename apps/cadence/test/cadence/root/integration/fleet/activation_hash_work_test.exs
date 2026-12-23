# planes:home root
# Applies a generation to a running mission, on Commanding's RunningMissionsTestSupport: an
# integration test (DEC-ORCH-29).
defmodule Cadence.Fleet.ActivationHashWorkTest do
  @moduledoc """
  QA-14501: a whole-fleet review and its approve hashed the same binding set again and again (six
  times in the review, five in the approve at 500 craft, 0.4 to 0.6 s each, CPU under the
  configuration lock). The hash is a pure function of the set, so one request computes it once per
  distinct set it holds; the count must not follow the number of craft, or the number of steps.

  The counts are the calls of `ContentBasis.digest/3` named `binding_set`, `Governance.hydrate_rows/4` and `PacketDefinitions.fetch_all/1` made by the test process
  (a process trace: other tests' calls are not seen).
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationPolicy
  alias Cadence.Fleet.ActivationRequests
  alias Cadence.Fleet.Activations
  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.SpacecraftConfiguration.Active, as: ConfigurationActive
  alias Cadence.Fleet.SpacecraftConfiguration.Review
  alias Cadence.Fleet.SpacecraftDrafts
  alias Cadence.Platform.Missions

  setup do
    # Persist reads each version back through the test verifier, which hashes too: the count is
    # the product's own.
    previous = Application.get_env(:cadence_fleet, :binding_set_storage_verifier)
    Application.put_env(:cadence_fleet, :binding_set_storage_verifier, nil)

    on_exit(fn ->
      Application.put_env(:cadence_fleet, :binding_set_storage_verifier, previous)
    end)
  end

  for craft <- [2, 6] do
    test "review and approve of #{craft} craft read and hash the binding set a fixed number of times" do
      %{mission: mission, scope: scope, approver: approver, tokens: tokens} =
        fleet!(unquote(craft))

      {review, request} =
        count_work(fn -> Review.request_many(scope, mission.mission_id, tokens) end)

      assert {:ok, request} = request
      # The active set read back and verified, and the new set planned: two distinct sets.
      assert review.hashes <= 2, "the review hashed #{review.hashes} times"

      # The active set, the plan's own check, the read-back of what was written (QA-14501): the plan
      # no longer hydrates the rows form a second time.
      assert review.hydrates <= 3, "the review hydrated the set #{review.hydrates} times"
      # One read each (the definitions are read back as a read decodes them: a set held in memory
      # does not always hash as its read-back, which is what the plan checks).
      assert review.packet_reads <= 3,
             "the review read the packet definitions #{review.packet_reads} times"

      {approve, result} =
        count_work(fn ->
          ActivationRequests.approve(
            approver,
            mission.mission_id,
            request.activation_request_id,
            %{
              "reason" => "hash work"
            }
          )
        end)

      assert {:ok, %{outcome: "applied"}} = result
      assert approve.hashes <= 1, "the approve hashed #{approve.hashes} times"
      assert approve.hydrates <= 1, "the approve hydrated the set #{approve.hydrates} times"
      assert approve.packet_reads <= 1
    end
  end

  describe "the lock phase of a review (R147, DEC-ORCH-29)" do
    for craft <- [2, 6] do
      test "hashes, compresses and expands nothing under the configuration lock at #{craft} craft" do
        %{mission: mission, scope: scope, tokens: tokens} = fleet!(unquote(craft))

        {work, result} =
          locked_work(fn -> Review.request_many(scope, mission.mission_id, tokens) end)

        assert {:ok, _request} = result
        assert work.in_lock.hashes == 0, "hashed #{work.in_lock.hashes} times under the lock"
        assert work.in_lock.compress == 0, "compressed under the lock"
        # The read-back of the new set (DEC-ORCH-29, condition 3) is the one expansion and the one
        # hydration left.
        assert work.in_lock.expand <= 1
        assert work.in_lock.hydrates <= 1
        # The work happened, outside it, and does not follow the number of craft.
        assert work.outside.hashes <= 2
        assert work.outside.compress == 1
      end
    end

    # Each input the plan was made from, changed between the phases: the plan is not reused, the
    # review gives the answer the database gives at that point, and what is stored reads back. An
    # active set that moved to the same content, and a packet definition nothing refers to, change
    # nothing the plan read: the plan is reused.
    for {name, expect} <- [
          draft_saved: :refused,
          version_moved: :ok,
          active_moved_content: :ok,
          active_moved_same_content: :reused,
          orphan_packet: :reused
        ] do
      test "#{name} between the phases: #{expect}" do
        %{mission: mission, scope: scope, approver: approver, tokens: tokens} = fleet!(2)
        org = mission.organization_id
        mid = mission.mission_id
        {:ok, other} = Review.request_many(scope, mid, tokens)
        [first, second] = tokens |> Map.keys() |> Enum.sort()
        mine = Map.take(tokens, [second])
        capture_plan_events()

        hook = between(unquote(name), mission, scope, approver, {first, second, mine}, other)

        result = Review.request_many(scope, mid, mine, between_phases: hook)

        reused = last_plan_event()

        case unquote(expect) do
          :refused ->
            assert {:error, :spacecraft_configuration_changed} = result
            refute reused

          :ok ->
            assert {:ok, request} = result
            refute reused
            assert request.binding_set_version > other.binding_set_version

          :reused ->
            assert {:ok, _request} = result
            assert reused
        end

        assert Enum.all?(Governance.verify_binding_set_storage(org, mid), & &1.ok?)
      end
    end
  end

  @protocol %{
    "downlink" => "tm",
    "uplink" => "tc",
    "frame_size" => 1115,
    "secondary_header_length" => 0,
    "insert_zone_length" => 0,
    "ocf_length" => 0,
    "truncated_primary_header" => false
  }

  # The last review's decision: its own, after any a hook's review made.
  defp last_plan_event(last \\ nil) do
    receive do
      {:plan, %{reused: reused}} -> last_plan_event(reused)
    after
      0 -> last
    end
  end

  defp capture_plan_events do
    id = "r147-plan-#{System.unique_integer([:positive])}"
    me = self()

    :telemetry.attach(
      id,
      [:cadence, :fleet, :review, :plan],
      fn _event, _measurements, meta, _config -> send(me, {:plan, meta}) end,
      nil
    )

    fn -> :telemetry.detach(id) end
  end

  # What happens between the review's two phases, as another operator would do it.
  defp between(:draft_saved, mission, scope, _approver, {_first, second, _mine}, _other) do
    fn -> save_protocol!(mission, scope, second) end
  end

  defp between(:version_moved, mission, scope, _approver, {_first, _second, mine}, _other) do
    fn -> {:ok, _} = Review.request_many(scope, mission.mission_id, mine) end
  end

  defp between(:active_moved_content, mission, scope, _approver, {first, _second, _mine}, _other) do
    fn ->
      mid = mission.mission_id
      token = save_protocol!(mission, scope, first)
      policy = ActivationPolicy.load(mission.organization_id, mid)

      {:ok, _} =
        ActivationPolicy.save(scope, mid, policy.token, %{
          "value" => %{"approval_requirement" => "direct"}
        })

      {:ok, request} = Review.request_many(scope, mid, %{first => token})
      {:ok, approved} = Activations.fetch_approved(request.activation_request_id)
      {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)
    end
  end

  defp between(:active_moved_same_content, _mission, _scope, approver, _ids, other) do
    fn ->
      {:ok, %{outcome: "applied"}} =
        ActivationRequests.approve(
          approver,
          other.mission_id,
          other.activation_request_id,
          %{"reason" => "moves the active set"}
        )
    end
  end

  defp between(:orphan_packet, mission, _scope, _approver, _ids, _other) do
    fn ->
      {:ok, set} = ConfigurationActive.binding_set(mission, active!(mission))
      packet = Enum.find_value(set.capability_instances, & &1.runtime_configuration)

      {:ok, _} =
        Governance.persist_packet_definition(mission.organization_id, %{
          packet
          | version: packet.version + 100,
            packet_name: "orphan"
        })
    end
  end

  defp save_protocol!(mission, scope, id) do
    spacecraft = fetch_craft!(mission, id)
    current = SpacecraftDrafts.snapshot(mission, spacecraft)

    {:ok, _} =
      SpacecraftDrafts.save(
        scope,
        mission.mission_id,
        id,
        current.token,
        Map.put(current.document, "protocol", @protocol)
      )

    SpacecraftDrafts.snapshot(mission, spacecraft).token
  end

  defp active!(mission) do
    {:ok, %{activation: activation}} = ConfigurationActive.load(mission)
    activation
  end

  defp fetch_craft!(mission, id) do
    {:ok, craft} = Spacecraft.fetch_spacecraft(mission.mission_id, id)
    craft
  end

  @locked [
    {Cadence.Boundary.ContentBasis, :digest, 3},
    {Cadence.Fleet.Governance.BindingSetStorage, :compress, 2},
    {Cadence.Fleet.Governance.BindingSetStorage, :expand, 2},
    {Cadence.Fleet.Governance, :hydrate_rows, 4}
  ]

  # The same calls as `count_work/1`, split by whether the configuration lock was held: the lock is
  # `ConfigurationLock.run/4` from its call to its return.
  defp locked_work(fun) do
    for {m, _f, _a} <- @locked, do: Code.ensure_loaded!(m)
    zero = %{hashes: 0, compress: 0, expand: 0, hydrates: 0}
    collector = spawn_link(fn -> collect_locked(false, %{in_lock: zero, outside: zero}) end)

    for mfa <- @locked, do: :erlang.trace_pattern(mfa, true, [:local])

    :erlang.trace_pattern(
      {Cadence.Fleet.ConfigurationLock, :run, 4},
      [{:_, [], [{:return_trace}]}],
      [:local]
    )

    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      result = fun.()
      :erlang.trace(self(), false, [:call])
      send(collector, {:count, self()})

      receive do
        {:count, counts} -> {counts, result}
      end
    after
      :erlang.trace(self(), false, [:call])
      for mfa <- @locked, do: :erlang.trace_pattern(mfa, false, [:local])
      :erlang.trace_pattern({Cadence.Fleet.ConfigurationLock, :run, 4}, false, [:local])
    end
  end

  defp collect_locked(locked?, counts) do
    receive do
      {:trace, _pid, :call, {Cadence.Fleet.ConfigurationLock, :run, _args}} ->
        collect_locked(true, counts)

      {:trace, _pid, :return_from, {Cadence.Fleet.ConfigurationLock, :run, _arity}, _value} ->
        collect_locked(false, counts)

      {:trace, _pid, :call, {Cadence.Boundary.ContentBasis, :digest, ["binding_set" | _]}} ->
        collect_locked(locked?, bump(counts, locked?, :hashes))

      {:trace, _pid, :call, {Cadence.Fleet.Governance.BindingSetStorage, :compress, _}} ->
        collect_locked(locked?, bump(counts, locked?, :compress))

      {:trace, _pid, :call, {Cadence.Fleet.Governance.BindingSetStorage, :expand, _}} ->
        collect_locked(locked?, bump(counts, locked?, :expand))

      {:trace, _pid, :call, {Cadence.Fleet.Governance, :hydrate_rows, _}} ->
        collect_locked(locked?, bump(counts, locked?, :hydrates))

      {:trace, _pid, _kind, _other} ->
        collect_locked(locked?, counts)

      {:trace, _pid, _kind, _other, _value} ->
        collect_locked(locked?, counts)

      {:count, from} ->
        send(from, {:count, counts})
    end
  end

  defp bump(counts, true, key), do: update_in(counts, [:in_lock, key], &(&1 + 1))
  defp bump(counts, false, key), do: update_in(counts, [:outside, key], &(&1 + 1))

  @traced [
    {Cadence.Boundary.ContentBasis, :digest, 3},
    {Cadence.Fleet.Governance, :hydrate_rows, 4},
    {Cadence.Models.PacketDefinitions, :fetch_all, 1}
  ]

  # The binding set hashes, hydrations and packet definition reads the calling process made while
  # `fun` ran. A process cannot be its own tracer, so a collector counts for it.
  defp count_work(fun) do
    for {m, _f, _a} <- @traced, do: Code.ensure_loaded!(m)
    collector = spawn_link(fn -> collect(%{hashes: 0, hydrates: 0, packet_reads: 0}) end)
    for mfa <- @traced, do: :erlang.trace_pattern(mfa, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      result = fun.()
      :erlang.trace(self(), false, [:call])
      send(collector, {:count, self()})

      receive do
        {:count, counts} -> {counts, result}
      end
    after
      :erlang.trace(self(), false, [:call])
      for mfa <- @traced, do: :erlang.trace_pattern(mfa, false, [:local])
    end
  end

  defp collect(counts) do
    receive do
      {:trace, _pid, :call, {Cadence.Boundary.ContentBasis, :digest, ["binding_set" | _]}} ->
        collect(Map.update!(counts, :hashes, &(&1 + 1)))

      {:trace, _pid, :call, {Cadence.Fleet.Governance, :hydrate_rows, _args}} ->
        collect(Map.update!(counts, :hydrates, &(&1 + 1)))

      {:trace, _pid, :call, {Cadence.Models.PacketDefinitions, :fetch_all, _args}} ->
        collect(Map.update!(counts, :packet_reads, &(&1 + 1)))

      {:trace, _pid, :call, _other} ->
        collect(counts)

      {:count, from} ->
        send(from, {:count, counts})
    end
  end

  # An activated mission of `craft` craft, with the tokens of their drafts: ready to review again.
  defp fleet!(craft) do
    org = "org-hash-work-#{craft}-#{System.unique_integer([:positive])}"
    mid = "mission-hash-work-#{craft}-#{System.unique_integer([:positive])}"

    {first, revision, _endpoint} = Fixtures.setup_imported_mission!(org, mid)
    others = for n <- 2..craft//1, do: persist_craft!(org, mid, n)
    crafts = [first | others]

    {:ok, mission} = Missions.fetch_mission(org, mid)
    scope = Fixtures.user_scope(org, "operator")
    policy = ActivationPolicy.load(org, mid)

    {:ok, _} =
      ActivationPolicy.save(scope, mid, policy.token, %{
        "value" => %{"approval_requirement" => "direct"}
      })

    document =
      Map.merge(ConfigurationInput.empty(), %{
        "catalog_revision_id" => revision.catalog_revision_id,
        "handled_apids" => [42]
      })

    tokens =
      for spacecraft <- crafts, into: %{} do
        :ok =
          Fixtures.change_set_switches!(org, mid, spacecraft.spacecraft_id, %{
            "telemetry_enabled" => true,
            "commanding_enabled" => true
          })

        current = SpacecraftDrafts.snapshot(mission, spacecraft)

        {:ok, _} =
          SpacecraftDrafts.save(scope, mid, spacecraft.spacecraft_id, current.token, document)

        {spacecraft.spacecraft_id, SpacecraftDrafts.snapshot(mission, spacecraft).token}
      end

    # The first activation: the one the measured review replaces.
    {:ok, request} = Review.request_many(scope, mid, tokens)
    {:ok, approved} = Activations.fetch_approved(request.activation_request_id)
    {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)

    tokens =
      for spacecraft <- crafts, into: %{} do
        {spacecraft.spacecraft_id, SpacecraftDrafts.snapshot(mission, spacecraft).token}
      end

    # From here an approval needs a second person.
    policy = ActivationPolicy.load(org, mid)

    {:ok, _} =
      ActivationPolicy.save(scope, mid, policy.token, %{
        "value" => %{"approval_requirement" => "independent"}
      })

    %{
      mission: mission,
      scope: scope,
      approver: Fixtures.user_scope(org, "approver"),
      tokens: tokens
    }
  end

  defp persist_craft!(org, mid, n) do
    craft = Fixtures.persist_spacecraft!(org, mid, display_name: "Craft #{n}", scid: 100 + n)
    {:ok, _endpoint} = SourceEndpoints.ensure_managed_source_endpoint(org, craft)
    {:ok, craft} = SpacecraftStore.update_spacecraft(org, %{craft | scid: 100 + n})
    craft
  end
end
