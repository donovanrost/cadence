defmodule CadenceWeb.Console.Fleet.FleetSourceTest do
  # One source per mission key, registered globally: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias CadenceWeb.Console.Fleet.FleetSource

  @wait_ms 2_000

  # QA-2307: the fleet read runs in a task, so the source answers while it is in progress.
  test "answers subscribe, note and its own state while a fleet read is running" do
    test = self()
    shared = %{counts: %{total: 0}, limits: %{configured: false}, spacecraft: []}

    load = fn _organization_id, _mission_id ->
      send(test, {:reading, self()})
      receive do: (:finish -> shared)
    end

    key = {"org-source-#{System.unique_integer([:positive])}", "mission-source"}
    source = start_supervised!({FleetSource, key: key, load: load})
    {organization_id, mission_id} = key

    # The first subscriber's read starts at once and then waits for the test.
    assert {^source, nil} = FleetSource.subscribe(organization_id, mission_id)
    assert_receive {:reading, first_read}, @wait_ms

    # While it runs: a second subscriber is added within the call's timeout, a change is noted, the
    # tick arrives, and the process still answers a synchronous request.
    late = spawn_link(fn -> subscriber(test) end)

    assert {^source, nil} =
             call_as(late, fn -> FleetSource.subscribe(organization_id, mission_id) end)

    :ok = FleetSource.note(organization_id, mission_id)
    send(source, :tick)
    assert %{task: %Task{}} = :sys.get_state(source)
    assert Process.alive?(first_read)

    # The read ends: both subscribers get it, the first read's.
    send(first_read, :finish)
    assert_receive {:fleet_delta, %{version: 1, from: 0, tick: false}}, @wait_ms
    assert_receive {:late_loaded, %{version: 1, tick: false}}, @wait_ms
    assert %{version: 1, shared: ^shared} = FleetSource.snapshot(organization_id, mission_id)

    # The tick that arrived meanwhile is answered by the next read, a heartbeat.
    assert_receive {:reading, second_read}, @wait_ms
    send(second_read, :finish)
    assert_receive {:fleet_delta, %{version: 2, from: 1, tick: true}}, @wait_ms
    assert_receive {:late_loaded, %{version: 2, tick: true}}, @wait_ms
  end

  test "a read that dies is a failed read: the source keeps its subscriber and carries on" do
    test = self()
    attempts = :counters.new(1, [])

    load = fn _organization_id, _mission_id ->
      :counters.add(attempts, 1, 1)

      if :counters.get(attempts, 1) == 1 do
        send(test, {:reading, self()})
        Process.sleep(:infinity)
      else
        %{counts: %{total: 0}, limits: %{configured: false}, spacecraft: []}
      end
    end

    key = {"org-source-#{System.unique_integer([:positive])}", "mission-source"}
    source = start_supervised!({FleetSource, key: key, load: load})
    {organization_id, mission_id} = key

    assert {^source, nil} = FleetSource.subscribe(organization_id, mission_id)
    assert_receive {:reading, stuck}, @wait_ms

    log =
      capture_log(fn ->
        Process.exit(stuck, :kill)

        # The tick retries; the source is the same process and its subscriber still gets a read.
        send(source, :tick)
        assert_receive {:fleet_delta, %{envelope: %{counts: %{total: 0}}, tick: true}}, @wait_ms
      end)

    assert log =~ "couldn't read the fleet"
    assert Process.alive?(source)
  end

  defp subscriber(test) do
    receive do
      {:call, from, fun} ->
        send(from, {:called, fun.()})
        subscriber(test)

      {:fleet_delta, delta} ->
        send(test, {:late_loaded, delta})
        subscriber(test)
    end
  end

  defp call_as(pid, fun) do
    send(pid, {:call, self(), fun})
    assert_receive {:called, result}, 1_000
    result
  end
end
