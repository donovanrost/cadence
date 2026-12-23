defmodule Cadence.Fleet.ConfigurationLock do
  @moduledoc """
  Serializes mission application configuration writes (and the reads that decide a write) in one
  transaction. Its place in the lock order (after the policy and generation locks) is
  `Cadence.Fleet.ActivationLocks`'.

  A read that only shows the configuration (a GET) does not take it: `read/2` runs the reads in one
  read-only, repeatable-read transaction. They see one snapshot of the mission without waiting for
  a writer or making a writer wait (QA-2103).
  """

  alias Cadence.Platform.Repo
  alias Ecto.Adapters.SQL

  @spec run(binary(), binary(), (-> result)) :: result | {:error, term()} when result: term()
  def run(organization_id, mission_id, operation, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_function(operation, 0) do
    identity = :erlang.term_to_binary({__MODULE__, organization_id, mission_id})
    <<key::signed-64, _rest::binary>> = :crypto.hash(:sha256, identity)

    case Repo.transaction(
           fn ->
             SQL.query!(Repo, "SELECT pg_advisory_xact_lock($1::bigint)", [key])

             complete_operation(operation.())
           end,
           opts
         ) do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Runs `operation` (reads only) in a read-only `REPEATABLE READ` transaction: every statement of it
  sees the same committed state, a write inside it fails, and no lock is taken. `{:error, reason}`
  from `operation` is returned as is.

  Under test the connection is already inside the sandbox's transaction, where Postgres refuses to
  change the isolation level; `config :cadence_fleet, :configuration_read_isolation` is `false`
  there and the transaction is only marked read-only.
  """
  @spec read((-> result), keyword()) :: result | {:error, term()} when result: term()
  def read(operation, opts \\ []) when is_function(operation, 0) do
    case Repo.transaction(
           fn ->
             SQL.query!(Repo, read_mode(), [])

             complete_operation(operation.())
           end,
           opts
         ) do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  defp read_mode do
    if Application.get_env(:cadence_fleet, :configuration_read_isolation, true),
      do: "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY",
      else: "SET LOCAL transaction_read_only = on"
  end

  defp complete_operation({:error, reason}), do: Repo.rollback(reason)
  defp complete_operation(result), do: result
end
