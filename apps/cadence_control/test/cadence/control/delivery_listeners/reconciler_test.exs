defmodule Cadence.Control.DeliveryListeners.ReconcilerTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Cadence.Control.DeliveryListeners.Reconciler
  alias Cadence.Control.FleetSupervisor.ProcessNamespace

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorizationApplied,
    ListenerAuthorizationStatus,
    ListenerBinding,
    ListenerStarted,
    UpdateListenerAuthorization
  }

  alias Cadence.DataFixtures.ListenerAuthorizations, as: Fixtures
  alias Cadence.Management.ProviderDeliveryCredentials.Contracts.Facts
  alias Cadence.Platform.ScopedReadUpdates

  defmodule FakeData do
    @moduledoc "The receiver's observation and command, recorded for the test that owns it."

    use Agent

    def start_link(test),
      do:
        Agent.start_link(fn -> %{test: test, statuses: [], effect: :installed} end,
          name: __MODULE__
        )

    def set(statuses, effect \\ :installed),
      do: Agent.update(__MODULE__, &%{&1 | statuses: statuses, effect: effect})

    def listener_authorizations(_namespace, _mission) do
      %{test: test, statuses: statuses} = Agent.get(__MODULE__, & &1)
      send(test, :observed)
      statuses
    end

    def update_listener_authorization(_ns, mission, contact, path, binding, :tcp_socket, request) do
      %{test: test, effect: effect} = Agent.get(__MODULE__, & &1)
      send(test, {:pushed, mission, contact, path, binding, request})

      case effect do
        {:error, _reason} = error ->
          error

        effect ->
          {:ok,
           %ListenerAuthorizationApplied{
             request_id: request.request_id,
             content_sha256: request.authorization.content_sha256,
             issued_at: request.authorization.issued_at,
             applied_at: DateTime.utc_now(),
             effect: effect,
             listener: :open
           }}
      end
    end
  end

  setup do
    mission = "mission_#{System.unique_integer([:positive])}"
    start_supervised!({FakeData, self()})
    %{mission: mission, namespace: ProcessNamespace.default()}
  end

  defp status(mission, binding_id, contact) do
    %ListenerAuthorizationStatus{
      realized_contact_id: contact,
      path_id: "path_#{contact}",
      provider_binding_id: "profile_#{binding_id}",
      adapter_key: :tcp_socket,
      binding: %ListenerBinding{
        organization_id: "org_1",
        mission_id: mission,
        provider_id: "provider_1",
        delivery_binding_id: binding_id,
        credential_ref: "cred_#{binding_id}",
        host: "127.0.0.1",
        port: 4100,
        mode: :mtls
      },
      held: nil
    }
  end

  # A resolver the test controls: it reports each binding it resolves and answers eligible.
  defp resolver(test) do
    fn binding ->
      send(test, {:resolved, binding.delivery_binding_id})

      Fixtures.authorization(
        organization_id: binding.organization_id,
        mission_id: binding.mission_id,
        delivery_binding_id: binding.delivery_binding_id,
        credential_ref: binding.credential_ref
      )
    end
  end

  defp start_reconciler!(mission, opts \\ []) do
    start_supervised!(
      {Reconciler,
       Keyword.merge(
         [
           mission_id: mission,
           data: FakeData,
           resolver: resolver(self()),
           tick_ms: 3_600_000
         ],
         opts
       )}
    )
  end

  test "resolves each distinct binding once and pushes it to every adapter holding it", %{
    mission: mission,
    namespace: namespace
  } do
    FakeData.set([
      status(mission, "t1", "c1"),
      status(mission, "t1", "c2"),
      status(mission, "t2", "c3")
    ])

    start_reconciler!(mission)
    assert :ok = Reconciler.reconcile(namespace, mission)

    assert_received {:resolved, first}
    assert_received {:resolved, second}
    assert Enum.sort([first, second]) == ["t1", "t2"]
    refute_received {:resolved, _again}

    pushes =
      for _ <- 1..3,
          do:
            (
              assert_received({:pushed, ^mission, contact, _path, _binding, request})
              {contact, request}
            )

    assert pushes |> Enum.map(&elem(&1, 0)) |> Enum.sort() == ["c1", "c2", "c3"]

    for {contact, %UpdateListenerAuthorization{} = request} <- pushes do
      assert request.realized_contact_id == contact
      assert request.path_id == "path_#{contact}"
      assert request.causation_id == nil
      assert request.authorization.mission_id == mission
      assert request.request_id == UpdateListenerAuthorization.request_id(request.authorization)
    end
  end

  test "reconciles on its tick", %{mission: mission} do
    FakeData.set([status(mission, "t1", "c1")])
    start_reconciler!(mission, tick_ms: 30)

    assert_receive {:pushed, ^mission, "c1", _path, _binding, _request}, 1_000
    assert_receive {:pushed, ^mission, "c1", _path, _binding, _request}, 1_000
  end

  test "a credential fact reconciles only the binding it names, in its own mission", %{
    mission: mission
  } do
    FakeData.set([status(mission, "t1", "c1"), status(mission, "t2", "c2")])
    start_reconciler!(mission)

    publish_fact(mission, "t1")
    assert_receive {:pushed, ^mission, "c1", _path, _binding, request}, 1_000
    assert request.causation_id =~ "cred_t1:revoked:"
    refute_receive {:pushed, ^mission, "c2", _path, _binding, _request}, 100
    refute_received {:resolved, "t2"}

    publish_fact("other_mission", "t2")
    refute_receive {:pushed, _mission, _contact, _path, _binding, _request}, 100
  end

  test "a started listener is pushed its authorization at once, and no other adapter is", %{
    mission: mission
  } do
    started = status(mission, "t1", "c1")
    FakeData.set([started, status(mission, "t1", "c2"), status(mission, "t2", "c3")])
    start_reconciler!(mission)

    # A restarted adapter reports a lapsed authorization (or none); the tick is an hour away.
    :ok = ListenerStarted.publish(%ListenerStarted{mission_id: mission, status: started})

    assert_receive {:pushed, ^mission, "c1", _path, _binding, request}, 1_000
    assert request.causation_id == "started"
    assert_receive {:resolved, "t1"}
    refute_receive {:pushed, ^mission, _other_contact, _path, _binding, _request}, 100
    refute_received {:resolved, "t2"}
  end

  test "a started listener of another mission is ignored", %{mission: mission} do
    FakeData.set([status(mission, "t1", "c1")])
    start_reconciler!(mission)

    other = status("other_mission", "t1", "c1")
    :ok = ListenerStarted.publish(%ListenerStarted{mission_id: "other_mission", status: other})

    refute_receive {:pushed, _mission, _contact, _path, _binding, _request}, 100
  end

  test "a configuration or provider change reconciles every listener of a watched organization",
       %{
         mission: mission,
         namespace: namespace
       } do
    FakeData.set([status(mission, "t1", "c1"), status(mission, "t2", "c2")])
    start_reconciler!(mission)

    Reconciler.watch(namespace, "org_1", mission)
    assert :ok = Reconciler.reconcile(namespace, mission)
    flush_pushes()

    for event <- [:configuration_changed, :providers_changed] do
      ScopedReadUpdates.publish(event, "org_1", mission)
      assert_receive {:pushed, ^mission, "c1", _path, _binding, _request}, 1_000
      assert_receive {:pushed, ^mission, "c2", _path, _binding, _request}, 1_000
    end
  end

  test "a binding that cannot be resolved is left to its lease and does not stop the others", %{
    mission: mission,
    namespace: namespace
  } do
    FakeData.set([status(mission, "bad", "c1"), status(mission, "t2", "c2")])
    good = resolver(self())

    start_reconciler!(mission,
      resolver: fn
        %{delivery_binding_id: "bad"} -> raise "management unavailable"
        binding -> good.(binding)
      end
    )

    log = capture_log(fn -> assert :ok = Reconciler.reconcile(namespace, mission) end)

    assert log =~ "bad"
    assert_received {:pushed, ^mission, "c2", _path, _binding, _request}
    refute_received {:pushed, ^mission, "c1", _path, _binding, _request}
  end

  test "an adapter that ignored, rejected or lost the push does not stop the reconciler", %{
    mission: mission,
    namespace: namespace
  } do
    FakeData.set([status(mission, "t1", "c1")], :ignored_older)
    start_reconciler!(mission)
    assert :ok = Reconciler.reconcile(namespace, mission)

    FakeData.set([status(mission, "t1", "c1")], {:error, :adapter_not_running})
    assert :ok = Reconciler.reconcile(namespace, mission)

    FakeData.set([status(mission, "t1", "c1")], :rejected_mismatch)
    log = capture_log(fn -> assert :ok = Reconciler.reconcile(namespace, mission) end)
    assert log =~ "refused the authorization"
  end

  test "with no listening adapter it resolves nothing", %{mission: mission, namespace: namespace} do
    FakeData.set([])
    start_reconciler!(mission)
    assert :ok = Reconciler.reconcile(namespace, mission)
    assert_received :observed
    refute_received {:resolved, _binding}
  end

  defp publish_fact(mission, binding) do
    Facts.publish_changed(%{
      organization_id: "org_1",
      mission_id: mission,
      provider_id: "provider_1",
      delivery_binding_id: binding,
      credential_ref: "cred_#{binding}",
      change: :revoked,
      occurred_at: DateTime.utc_now()
    })
  end

  defp flush_pushes do
    receive do
      {:pushed, _mission, _contact, _path, _binding, _request} -> flush_pushes()
      {:resolved, _binding} -> flush_pushes()
      :observed -> flush_pushes()
    after
      0 -> :ok
    end
  end
end
