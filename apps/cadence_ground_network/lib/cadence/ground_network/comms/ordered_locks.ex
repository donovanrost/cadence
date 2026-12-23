defmodule Cadence.GroundNetwork.Comms.OrderedLocks do
  @moduledoc """
  Transaction-scoped advisory locks for a batched transport run (QA-13401), taken in one fixed
  order.

  A one-by-one write takes `pg_advisory_xact_lock(hashtext(name))` for one name. A run that
  locks many names must take them in the same order everywhere, or two runs that overlap lock in
  opposite orders and deadlock. `acquire/1` takes the names' keys in ascending key order, so the
  order is a property of the keys, not of the ops. The order is not left to the planner: the keys
  are read sorted, then locked by a loop that runs them in that order (a `SELECT
  pg_advisory_xact_lock(...) ORDER BY` leaves the order in which the function is called to the
  executor).

  The names are the ones the single-op writers use (`"listen_port:<port>"`,
  `"transport_version:<mission>:<id>"`), so a batched run and a one-by-one write exclude each other.
  Two statements however many names.
  """

  alias Cadence.Platform.Repo

  @doc "Takes the lock of every name, ascending by key; a repeated name or a held lock is fine."
  @spec acquire([binary()]) :: :ok
  def acquire([]), do: :ok

  def acquire(names) when is_list(names) do
    %{rows: [[keys]]} =
      Repo.query!(
        """
        SELECT coalesce(array_agg(k ORDER BY k), '{}'::integer[])
        FROM (SELECT DISTINCT hashtext(name) AS k FROM unnest($1::text[]) AS name) AS keys
        """,
        [Enum.uniq(names)]
      )

    true = Enum.all?(keys, &is_integer/1)

    # The keys are integers read from the database, so the literal is safe.
    Repo.query!("""
    DO $lock$
    DECLARE key integer;
    BEGIN
      FOREACH key IN ARRAY ARRAY[#{Enum.join(keys, ",")}]::integer[] LOOP
        PERFORM pg_advisory_xact_lock(key);
      END LOOP;
    END
    $lock$
    """)

    :ok
  end

  @doc "The lock name of a listen port (the one `ListenClaims.guard/4` takes)."
  @spec port_name(pos_integer()) :: binary()
  def port_name(port), do: "listen_port:#{port}"

  @doc "The lock name of a transport's version writes (the one `TransportStore` takes)."
  @spec version_name(binary(), binary()) :: binary()
  def version_name(mission_id, transport_id),
    do: "transport_version:#{mission_id}:#{transport_id}"
end
