defmodule Cadence.Workspace.OrganizationAudit.TriggerTest do
  @moduledoc """
  R108c: facts of one organization inside the window give one refresh request (a trailing
  debounce, capped), and organizations do not share timers.
  """
  use ExUnit.Case, async: false

  alias Cadence.Platform.Audited
  alias Cadence.Platform.EventBus
  alias Cadence.Workspace.OrganizationAudit.Trigger

  @bus_opts [delivery: :sync, before_notify: nil]

  setup do
    bus = start_supervised!({EventBus, [{:name, nil} | @bus_opts]})
    %{bus: bus}
  end

  defp start_trigger(bus, opts) do
    test = self()
    request = fn organization_id -> send(test, {:requested, organization_id}) end
    start_supervised!({Trigger, [name: nil, event_bus: bus, request: request] ++ opts})
  end

  defp publish(bus, organization_id, kind \\ "access") do
    :ok =
      EventBus.publish(bus, {:cadence, :platform, :audited}, %Audited{
        organization_id: organization_id,
        kind: kind
      })
  end

  test "facts inside the window give one request, after the window", %{bus: bus} do
    start_trigger(bus, debounce_ms: 100, max_wait_ms: 1_000)

    for kind <- ["access", "config", "account"], do: publish(bus, "org-a", kind)
    refute_receive {:requested, _}, 50
    assert_receive {:requested, "org-a"}, 500
    refute_receive {:requested, _}, 200
  end

  test "a later fact moves the end of the window out (trailing)", %{bus: bus} do
    start_trigger(bus, debounce_ms: 120, max_wait_ms: 2_000)

    publish(bus, "org-a")
    Process.sleep(80)
    publish(bus, "org-a")
    # 80 ms after the first fact the timer would have fired at 120; the second moved it to 200.
    refute_receive {:requested, _}, 90
    assert_receive {:requested, "org-a"}, 500
    refute_receive {:requested, _}, 200
  end

  test "the cap fires under a steady stream of facts", %{bus: bus} do
    start_trigger(bus, debounce_ms: 100, max_wait_ms: 250)

    # A fact every 40 ms never leaves a quiet 100 ms, so only the cap can fire it.
    for _ <- 1..10 do
      publish(bus, "org-a")
      Process.sleep(40)
    end

    assert_receive {:requested, "org-a"}, 100
  end

  test "organizations do not share timers", %{bus: bus} do
    start_trigger(bus, debounce_ms: 100, max_wait_ms: 1_000)

    publish(bus, "org-a")
    Process.sleep(60)
    publish(bus, "org-b")

    assert_receive {:requested, "org-a"}, 500
    # org-b's timer started later and was not moved by, nor merged into, org-a's.
    assert_receive {:requested, "org-b"}, 500
    refute_receive {:requested, _}, 150
  end

  test "a fact after the window starts a new one", %{bus: bus} do
    start_trigger(bus, debounce_ms: 50, max_wait_ms: 1_000)

    publish(bus, "org-a")
    assert_receive {:requested, "org-a"}, 500
    publish(bus, "org-a")
    assert_receive {:requested, "org-a"}, 500
  end
end
