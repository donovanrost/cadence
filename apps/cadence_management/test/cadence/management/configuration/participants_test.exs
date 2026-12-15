defmodule Cadence.Management.Configuration.ParticipantsTest do
  @moduledoc """
  The activation participant registry (ADR-026 S1): kinds by phase then registration order, the
  fan-out of `assess`, `on_apply`, `after_activation` and `uses`, and the five uses of a transport
  or station that the registry always guarantees.
  """
  use Cadence.UnitCase, async: false

  alias Cadence.Management.Configuration.Contracts.FleetDelta
  alias Cadence.Management.Configuration.Participants

  defmodule First do
    @behaviour Cadence.Management.Configuration.Contracts.ActivationParticipant

    def key, do: :first
    def config_kinds, do: [{KindA, :holds}, {KindB, :entity}]

    def assess(_org, _mission, %{mode: :preview}), do: %{holds: [:first_hold], refusals: []}
    def assess(_org, _mission, %{mode: :apply}), do: %{holds: [], refusals: [:first_refusal]}

    def on_apply(:before_activation, _org, _mission, _delta, _ctx), do: {:ok, :first_output}
    def on_apply(_stage, _org, _mission, _delta, _ctx), do: :ok

    def after_activation(_org, _mission, %{stage: :converged}), do: {:error, :first_failed}
    def after_activation(_org, _mission, _applied), do: send(self(), :first_ran) && :ok

    def uses(_org, _mission, {:transport, ids}, _opts),
      do: Map.new(ids, &{&1, %{routes: %{count: 2, items: [:r]}}})

    def uses(_org, _mission, {:spacecraft, ids}, _opts), do: Map.new(ids, &{&1, %{a: 1}})
    def uses(_org, _mission, _subject, _opts), do: %{}
  end

  defmodule Second do
    @behaviour Cadence.Management.Configuration.Contracts.ActivationParticipant

    def key, do: :second
    def config_kinds, do: [{KindC, :derived}, {KindD, :entity}, {KindE, :holds}]

    def after_activation(_org, _mission, _applied), do: send(self(), :second_ran) && :ok

    def uses(_org, _mission, {:spacecraft, ids}, _opts), do: Map.new(ids, &{&1, %{b: 2}})
    def uses(_org, _mission, _subject, _opts), do: %{}
  end

  setup do
    previous = Application.get_env(:cadence_management, :activation_participants)
    Application.put_env(:cadence_management, :activation_participants, [First, Second])

    on_exit(fn ->
      Application.put_env(:cadence_management, :activation_participants, previous)
    end)
  end

  test "kinds are ordered by phase, then by registration" do
    assert Enum.map(Participants.kinds(), &elem(&1, 0)) == [KindB, KindD, KindC, KindA, KindE]
  end

  test "assess concatenates holds (preview) and refusals (apply) in registration order" do
    assert %{holds: [:first_hold], refusals: []} =
             Participants.assess("o", "m", %FleetDelta{mode: :preview})

    assert {:error, :first_refusal} = Participants.refusal("o", "m", %FleetDelta{})
  end

  test "on_apply keeps each output under its participant's key and ignores the rest" do
    assert {:ok, %{first: :first_output}} =
             Participants.on_apply(:before_activation, "o", "m", %FleetDelta{}, %{})

    assert {:ok, %{}} =
             Participants.on_apply(:configurations_compiled, "o", "m", %FleetDelta{}, %{})
  end

  test "after_activation runs every participant and returns the first error" do
    assert :ok = Participants.after_activation("o", "m", %{stage: :committed})
    assert_received :first_ran
    assert_received :second_ran

    assert {:error, :first_failed} = Participants.after_activation("o", "m", %{stage: :converged})
    assert_received :second_ran
  end

  test "uses merge per id, and a transport or station always has its five uses" do
    assert %{"s" => %{a: 1, b: 2}} = Participants.uses("o", "m", {:spacecraft, ["s"]})

    assert %{"t" => uses} = Participants.uses("o", "m", {:transport, ["t"]})

    assert uses.routes == %{count: 2, items: [:r]}

    assert Map.keys(uses) |> Enum.sort() ==
             [:booked_passes, :listening_now, :profile_routes, :routes, :transports]

    assert %{"g" => %{booked_passes: %{count: 0, next_at: nil}}} =
             Participants.uses("o", "m", {:ground_station, ["g"]})
  end
end
