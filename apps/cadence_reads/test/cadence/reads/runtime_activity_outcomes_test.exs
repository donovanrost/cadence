defmodule Cadence.Reads.RuntimeActivityOutcomesTest do
  use Cadence.DataCase, async: false

  alias Cadence.Control.Commanding
  alias Cadence.MissionRuntime.RuntimeObservables.RuntimeActivity
  alias Cadence.Reads.CommandObservables.RuntimeActivityOutcomes, as: CommandingOutcomes

  defmodule Outcomes do
    @behaviour Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes

    @impl true
    def outcomes(organization_id, mission_id, ids) do
      send(Process.get(:outcomes_test_pid), {:outcomes, organization_id, mission_id, ids})
      Enum.map(ids, &%{command_release_attempt_id: &1, lifecycle_state: :satisfied})
    end
  end

  setup do
    original = Application.fetch_env(:cadence_mission_runtime, :runtime_activity_outcomes)
    Process.put(:outcomes_test_pid, self())

    on_exit(fn ->
      case original do
        {:ok, value} ->
          Application.put_env(:cadence_mission_runtime, :runtime_activity_outcomes, value)

        :error ->
          Application.delete_env(:cadence_mission_runtime, :runtime_activity_outcomes)
      end
    end)
  end

  test "the registered module is asked for the release attempts and its answer is used" do
    Application.put_env(:cadence_mission_runtime, :runtime_activity_outcomes, Outcomes)

    assert [%{command_release_attempt_id: "a1"}, %{command_release_attempt_id: "a2"}] =
             RuntimeActivity.default_command_verifier_instances("org", "mission",
               command_release_attempt_ids: ["a1", "a2"]
             )

    assert_received {:outcomes, "org", "mission", ["a1", "a2"]}
  end

  test "no release attempts never reach the registered module" do
    Application.put_env(:cadence_mission_runtime, :runtime_activity_outcomes, Outcomes)

    assert RuntimeActivity.default_command_verifier_instances("org", "mission", []) == []

    assert RuntimeActivity.default_command_verifier_instances("org", "mission",
             command_release_attempt_ids: []
           ) == []

    refute_received {:outcomes, _, _, _}
  end

  test "nothing registered means no outcomes" do
    Application.delete_env(:cadence_mission_runtime, :runtime_activity_outcomes)

    assert RuntimeActivity.default_command_verifier_instances("org", "mission",
             command_release_attempt_ids: ["a1"]
           ) == []
  end

  test "the layer config registers the commanding implementation, which asks Commanding per attempt" do
    assert Application.fetch_env!(:cadence_mission_runtime, :runtime_activity_outcomes) ==
             CommandingOutcomes

    ids = [Ecto.UUID.generate(), Ecto.UUID.generate()]

    expected =
      Enum.flat_map(ids, fn id ->
        Commanding.list_command_verifier_instances("org", "mission",
          command_release_attempt_id: id
        )
      end)

    assert CommandingOutcomes.outcomes("org", "mission", ids) == expected
  end
end
