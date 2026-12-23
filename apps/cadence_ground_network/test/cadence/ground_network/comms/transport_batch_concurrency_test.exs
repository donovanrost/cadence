defmodule Cadence.GroundNetwork.Comms.TransportBatchConcurrencyTest do
  @moduledoc """
  QA-13401 (R136): runs that overlap on a listen port. The port locks are real advisory locks, so
  these tests use real connections (`sandbox: false`) and committed rows, which they delete after.
  The claim of the run that commits first is seen by the one that waited for it: exactly one of two
  missions gets a port, whichever way they race, and the locks of a batched run are taken in key
  order, so two runs that name the same ports in opposite orders cannot deadlock.
  """
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ChangeSets.Pipeline
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.{ListenClaims, OrderedLocks, TransportStore}
  alias Cadence.Platform.Auth.MissionOrganizationCache
  alias Cadence.Platform.Repo
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :data

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    MissionOrganizationCache.reset()

    suffix = System.unique_integer([:positive])
    a = %{org: "org-tbc-a-#{suffix}", mission: "mission-tbc-a-#{suffix}"}
    b = %{org: "org-tbc-b-#{suffix}", mission: "mission-tbc-b-#{suffix}"}

    for %{org: org, mission: mission} <- [a, b],
        do: Cadence.DataCase.persist_mission_scope(org, mission)

    on_exit(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)
      missions = [a.mission, b.mission]
      orgs = [a.org, b.org]

      for table <- ["ground_network.comms_transports", "ground_network.contact_provider_profiles"] do
        Repo.query!("DELETE FROM #{table} WHERE mission_id = ANY($1)", [missions])
      end

      Repo.query!("DELETE FROM platform.missions WHERE mission_id = ANY($1)", [missions])
      Repo.query!("DELETE FROM platform.organizations WHERE organization_id = ANY($1)", [orgs])
    end)

    %{a: a, b: b, port: 40_000 + rem(suffix, 20_000)}
  end

  test "of two missions racing for a port, the one that locked it first keeps it", ctx do
    holder = hold_run(ctx.a, [create("t-a", ctx.port)])
    holder_pid = holder.pid
    assert_receive {:ran, ^holder_pid, %{errors: []}}, 5_000

    # The second run waits at the port lock the first holds (a run that skipped it would read no
    # claim and pass).
    waiter = hold_run(ctx.b, [create("t-b", ctx.port)])
    waiter_pid = waiter.pid
    wait_until_blocked()
    refute_received {:ran, ^waiter_pid, _}

    send(holder.pid, :commit)
    assert_receive {:ran, ^waiter_pid, %{errors: [%{entity_id: "t-b", errors: [error]}]}}, 5_000
    assert error.path == "configuration.port"
    assert error.message == ListenClaims.message()

    send(waiter.pid, :commit)
    assert {:ok, _} = Task.await(holder)
    assert {:ok, _} = Task.await(waiter)

    assert {:ok, %{version: 1}} = TransportStore.fetch_transport(ctx.a.org, ctx.a.mission, "t-a")

    assert {:error, :transport_not_found} =
             TransportStore.fetch_transport(ctx.b.org, ctx.b.mission, "t-b")
  end

  test "a one-by-one write waits for a batched run's port lock and sees its claim", ctx do
    holder = hold_run(ctx.a, [create("t-a", ctx.port)])
    holder_pid = holder.pid
    assert_receive {:ran, ^holder_pid, %{errors: []}}, 5_000

    single =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        TransportStore.persist_transport(
          ctx.b.org,
          Transport.new(%{
            transport_id: "t-single",
            mission_id: ctx.b.mission,
            display_name: "Single",
            configuration: listen(ctx.port)
          })
        )
      end)

    wait_until_blocked()
    assert Task.yield(single, 50) == nil

    send(holder.pid, :commit)
    assert {:error, {:listen_endpoint_claimed, %{port: port}}} = Task.await(single, 5_000)
    assert port == ctx.port
    assert {:ok, _} = Task.await(holder)
  end

  test "the locks of a run are taken in key order: it holds the low keys while it waits for the high one" do
    names = for n <- 1..6, do: "r136-order-#{System.unique_integer([:positive])}-#{n}"
    shuffled = Enum.shuffle(names)
    test = self()

    keys =
      Repo.query!("SELECT hashtext(n) FROM unnest($1::text[]) AS n ORDER BY 1", [names]).rows
      |> Enum.map(&hd/1)

    highest = List.last(keys)

    # Another transaction holds the highest key.
    holder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(fn ->
          Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [highest])
          send(test, :held)

          receive do
            :release -> :ok
          end
        end)
      end)

    assert_receive :held, 5_000

    runner =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(fn ->
          send(test, {:pid, Repo.query!("SELECT pg_backend_pid()").rows |> hd() |> hd()})
          OrderedLocks.acquire(shuffled)
          send(test, :acquired)
        end)
      end)

    assert_receive {:pid, pid}, 5_000
    wait_until_blocked()

    # It was asked for the names in a shuffled order, and holds every key below the highest.
    assert {granted, waiting} = advisory_locks(pid)
    assert Enum.sort(granted) == Enum.sort(Enum.drop(keys, -1))
    assert waiting == [highest]

    send(holder.pid, :release)
    assert_receive :acquired, 5_000
    assert {:ok, _} = Task.await(runner)
    assert {:ok, _} = Task.await(holder)
  end

  test "two runs that name the same ports in opposite orders both finish", ctx do
    ports = for n <- 1..8, do: ctx.port + n

    first = hold_run(ctx.a, for(port <- ports, do: create("a-#{port}", port)))
    first_pid = first.pid
    assert_receive {:ran, ^first_pid, %{errors: []}}, 5_000

    second = hold_run(ctx.b, for(port <- Enum.reverse(ports), do: create("b-#{port}", port)))
    second_pid = second.pid

    wait_until_blocked()
    send(first.pid, :commit)

    assert_receive {:ran, ^second_pid, %{errors: errors}}, 5_000
    # Every port was the first run's: the second is refused op by op, never deadlocked.
    assert length(errors) == length(ports)

    send(second.pid, :commit)
    assert {:ok, _} = Task.await(first)
    assert {:ok, _} = Task.await(second)
  end

  # A change-set run in its own transaction, kept open until told to commit.
  defp hold_run(%{org: org, mission: mission}, ops) do
    test = self()

    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Repo.transaction(fn ->
        result = Pipeline.run(org, mission, 1, ops)
        send(test, {:ran, self(), result})

        receive do
          :commit -> result
        end
      end)
    end)
  end

  defp create(id, port) do
    %{
      op_id: "op-#{id}",
      change_id: "change-#{id}",
      kind: "transport",
      entity_id: id,
      action: "create",
      payload: %{
        "document" => %{
          "display_name" => id,
          "origin" => "direct",
          "transport_kind" => "tcp_socket",
          "metadata" => %{},
          "configuration" => listen(port)
        }
      },
      base: %{},
      touched_paths: []
    }
  end

  defp listen(port) do
    %{
      "mode" => "listen",
      "expected_peer_addresses" => ["127.0.0.1/32"],
      "direction_capability" => "inbound",
      "host" => "0.0.0.0",
      "port" => port,
      "framing_mode" => "raw",
      "tls_enabled" => "false"
    }
  end

  # Until a transaction is waiting for an advisory lock.
  defp wait_until_blocked(deadline \\ System.monotonic_time(:millisecond) + 5_000) do
    %{rows: [[waiting]]} =
      Repo.query!("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted")

    cond do
      waiting > 0 -> :ok
      System.monotonic_time(:millisecond) > deadline -> flunk("no run is waiting for a lock")
      true -> wait_until_blocked(deadline)
    end
  end

  # The advisory keys a backend holds, and the ones it waits for.
  defp advisory_locks(pid) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT ((classid::bigint << 32) | objid::bigint)::bigint, granted
        FROM pg_locks WHERE locktype = 'advisory' AND pid = $1
        """,
        [pid]
      )

    {for([key, true] <- rows, do: key), for([key, false] <- rows, do: key)}
  end
end
