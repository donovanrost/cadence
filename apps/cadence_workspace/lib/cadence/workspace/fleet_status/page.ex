defmodule Cadence.Workspace.FleetStatus.Page do
  @moduledoc """
  The vocabulary of a page of the fleet, worst first (R50a, R73): the state ranks and the cursor.
  `FleetStatus.page/3` judges each heard spacecraft's state once (`FleetStatus`'s rule, DEC-R47-2)
  and hands Fleet its rank; Fleet orders, filters, counts and cuts the page in one statement
  (`Cadence.Fleet.Spacecraft.fleet_page/5`) and never learns what makes a spacecraft stale.

  **Order.** State rank (critical, caution, stale, never heard, nominal), then more violating
  points first, then SCID (no SCID last), then id. The cursor is the last row's key, so a row that
  stays where it is is neither repeated nor skipped between pages, whatever changes around it.

  Filters (all optional): `:state` (a list of states), `:plane`, `:profile` (a profile id), `:q`
  (name contains it, any case, or the SCID starts with it), `:contact` (true keeps the spacecraft in
  contact now) and `:ids`. `matched` counts every row the filters keep, not the page, and the
  counts are those of those rows (R66: the stat strip of a filtered Fleet), a fixed-size answer
  whatever the fleet.
  """

  @rank %{critical: 0, caution: 1, stale: 2, never_heard: 3, nominal: 4}
  @states Map.keys(@rank)

  @doc "The states a filter may name, worst first."
  @spec states() :: [Cadence.Workspace.FleetStatus.state()]
  def states, do: Enum.sort_by(@states, &Map.fetch!(@rank, &1))

  @doc "A state's rank: 0 (critical) to 4 (nominal)."
  @spec rank(Cadence.Workspace.FleetStatus.state()) :: 0..4
  def rank(state), do: Map.fetch!(@rank, state)

  @doc "The cursor of the page that ends at `{rank, violating, scid, id}`."
  @spec encode({0..4, non_neg_integer(), integer() | nil, binary()}) :: binary()
  def encode({rank, violating, scid, id}) do
    [rank, violating, scid, id]
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  @doc "The key a cursor names, `{rank, violating, scid | nil, id}`; nil for no cursor."
  @spec decode(binary() | nil) ::
          {:ok, {0..4, non_neg_integer(), integer() | nil, binary()} | nil}
          | {:error, :invalid_cursor}
  def decode(nil), do: {:ok, nil}

  def decode(cursor) when is_binary(cursor) and byte_size(cursor) <= 1_024 do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [rank, violating, scid, id]}
         when rank in 0..4 and is_integer(violating) and violating >= 0 and is_binary(id) and
                (is_integer(scid) or is_nil(scid)) <- Jason.decode(json) do
      {:ok, {rank, violating, scid, id}}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  def decode(_cursor), do: {:error, :invalid_cursor}
end
