defmodule Cadence.Fleet.ConfigurationLockTest do
  @moduledoc """
  QA-2103: a configuration read (`ConfigurationLock.read/2`) takes no lock. It runs in a read-only,
  repeatable-read transaction, so it neither waits for a writer holding `run/4` nor makes one wait,
  and it cannot write. The sandbox's connection is already inside the test's transaction, where
  Postgres refuses to change the isolation level, so these tests use real connections
  (`sandbox: false`) and touch no table: the reads are `SHOW` and `pg_locks`.
  `async: false`: the isolation setting is application config.
  """
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ConfigurationLock
  alias Cadence.Platform.Repo
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    previous = Application.fetch_env(:cadence_fleet, :configuration_read_isolation)
    Application.put_env(:cadence_fleet, :configuration_read_isolation, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:cadence_fleet, :configuration_read_isolation, value)
        :error -> Application.delete_env(:cadence_fleet, :configuration_read_isolation)
      end
    end)
  end

  defp show(setting), do: Repo.query!("SHOW #{setting}").rows |> hd() |> hd()

  defp advisory_locks_held,
    do:
      Repo.query!(
        "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()"
      ).rows
      |> hd()
      |> hd()

  test "a read runs read-only at repeatable read and holds no lock" do
    assert %{isolation: "repeatable read", read_only: "on", locks: 0} =
             ConfigurationLock.read(fn ->
               %{
                 isolation: show("transaction_isolation"),
                 read_only: show("transaction_read_only"),
                 locks: advisory_locks_held()
               }
             end)

    # The writers' side of the same module takes the mission's advisory lock and reads committed.
    assert %{isolation: "read committed", locks: 1} =
             ConfigurationLock.run("org-lock", "mission-lock", fn ->
               %{isolation: show("transaction_isolation"), locks: advisory_locks_held()}
             end)
  end

  test "a read cannot write, and an error from it is returned as it is" do
    assert_raise Postgrex.Error, ~r/read-only transaction/, fn ->
      ConfigurationLock.read(fn -> Repo.query!("CREATE TEMP TABLE r42_probe (id int)") end)
    end

    assert {:error, :nope} = ConfigurationLock.read(fn -> {:error, :nope} end)
    assert :value = ConfigurationLock.read(fn -> :value end)
  end

  test "a read finishes while a writer holds the mission's lock" do
    test = self()

    writer =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        ConfigurationLock.run("org-lock", "mission-lock", fn ->
          send(test, :locked)

          receive do
            :release -> :released
          end
        end)
      end)

    assert_receive :locked, 5_000

    # The same mission's lock is held, and a reader does not wait for it.
    reader = Task.async(fn -> ConfigurationLock.read(fn -> :read end) end)
    assert {:ok, :read} = Task.yield(reader, 5_000) || Task.shutdown(reader)

    send(writer.pid, :release)
    assert Task.await(writer) == :released
  end
end
