defmodule Cadence.Workspace.OrganizationAudit.RefresherTest do
  @moduledoc """
  R108c: a request that arrives while a build runs is not lost. It marks the organization dirty,
  and one more build runs when the running one ends, however many requests came meanwhile.
  """
  use ExUnit.Case, async: false

  alias Cadence.Workspace.OrganizationAudit.Refresher

  setup do
    previous = Application.get_env(:cadence_workspace, :organization_audit_refresh)
    Application.put_env(:cadence_workspace, :organization_audit_refresh, :background)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_workspace, :organization_audit_refresh, previous),
        else: Application.delete_env(:cadence_workspace, :organization_audit_refresh)
    end)

    test = self()

    # A build tells the test it began and waits to be released.
    build = fn organization_id ->
      send(test, {:building, organization_id, self()})

      receive do
        :release -> :ok
      end
    end

    name = :"refresher_#{System.unique_integer([:positive])}"
    start_supervised!({Refresher, name: name, build: build})
    %{server: name}
  end

  test "a request during a build triggers exactly one more build", %{server: server} do
    Refresher.request("org-a", server)
    assert_receive {:building, "org-a", first}

    # Three requests while it runs: one more build, not three, and not none.
    for _ <- 1..3, do: Refresher.request("org-a", server)
    refute_receive {:building, "org-a", _}, 100

    send(first, :release)
    assert_receive {:building, "org-a", second}, 1_000
    refute second == first

    # Nothing more was queued: the second build ends the work.
    send(second, :release)
    refute_receive {:building, "org-a", _}, 200
    assert GenServer.call(server, :in_flight) == []
  end

  test "a request with no build running starts one, and none while it runs is double-counted", %{
    server: server
  } do
    Refresher.request("org-a", server)
    assert_receive {:building, "org-a", first}
    assert GenServer.call(server, :in_flight) == ["org-a"]

    send(first, :release)
    refute_receive {:building, "org-a", _}, 200
  end

  test "organizations queue independently", %{server: server} do
    Refresher.request("org-a", server)
    assert_receive {:building, "org-a", a}
    Refresher.request("org-b", server)
    assert_receive {:building, "org-b", b}

    Refresher.request("org-a", server)
    send(b, :release)
    refute_receive {:building, "org-b", _}, 100

    send(a, :release)
    assert_receive {:building, "org-a", _again}, 1_000
  end
end
