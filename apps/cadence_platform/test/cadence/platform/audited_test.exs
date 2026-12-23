defmodule Cadence.Platform.AuditedTest do
  @moduledoc "R108c: the audited-write fact."
  use ExUnit.Case, async: false

  alias Cadence.Platform.Audited
  alias Cadence.Platform.EventBus

  defmodule Collector do
    @moduledoc false
    use GenServer

    def start_link(test_pid), do: GenServer.start_link(__MODULE__, test_pid)
    def init(test_pid), do: {:ok, test_pid}

    def handle_call({:cadence_fact, _topic, fact}, _from, test_pid) do
      send(test_pid, {:fact, fact})
      {:reply, :ok, test_pid}
    end

    def handle_cast({:cadence_fact, _topic, fact}, test_pid) do
      send(test_pid, {:fact, fact})
      {:noreply, test_pid}
    end
  end

  test "publishing with no subscriber is a no-op" do
    bus = start_supervised!({EventBus, [name: nil, delivery: :sync, before_notify: nil]})
    assert :ok = EventBus.publish(bus, {:cadence, :platform, :audited}, :nobody_listens)
    assert :ok = Audited.publish("org-1", "access")
  end

  test "a subscriber gets the organization, the kind and the mission, and no event text" do
    collector = start_supervised!({Collector, self()})
    :ok = EventBus.subscribe({:cadence, :platform, :audited}, collector)

    :ok = Audited.publish("org-1", "config", "mission-1")
    :ok = Audited.publish("org-1", "access")

    assert_receive {:fact,
                    %Audited{organization_id: "org-1", kind: "config", mission_id: "mission-1"}}

    assert_receive {:fact,
                    %Audited{organization_id: "org-1", kind: "access", mission_id: nil} = fact}

    assert Map.keys(Map.from_struct(fact)) |> Enum.sort() == [
             :kind,
             :mission_id,
             :organization_id
           ]
  end

  test "the kinds are closed" do
    assert Audited.kinds() ==
             ~w(config commanding access alarms contacts data provider_accounts account platform)

    assert_raise FunctionClauseError, fn -> Audited.publish("org-1", "weather") end
  end

  test "publish_result announces a success and passes every result through" do
    assert {:ok, 1} = Audited.publish_result({:ok, 1}, "org-1", "access")
    assert {:ok, 1, 2, 3} = Audited.publish_result({:ok, 1, 2, 3}, "org-1", "contacts")
    assert :ok = Audited.publish_result(:ok, "org-1", "access")
    assert {:error, :nope} = Audited.publish_result({:error, :nope}, "org-1", "access")
  end
end
