defmodule Cadence.Fleet.SpacecraftNames do
  @moduledoc """
  Spacecraft id → name and SCID for a mission (#847): what a screen needs to name the craft its
  own rows carry (Plan, Re-plan), without the fleet read's telemetry and limits.

  Shapes, each bounded per request:
  - **By ids** (`by_ids/3`) or **by SCIDs** (`by_scids/3`): at most 100, the small sets a screen
    already knows (archived spacecraft are named too: a saved scope may hold one).
  - **Search** (`search/4`): name contains the text or SCID starts with it (blank: every active
    spacecraft), at most 50 a page, with the
    number of matches (`Directory.search_spacecraft/3`, the rule of a dashboard's scope picker).
    There is no unbounded form.

  Rows are `%{"id", "name", "scid"}` from `SpacecraftStore` (no metadata loaded).
  """

  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.Spacecraft

  @max_ids 100

  @doc "The names of the given spacecraft (unknown ids are left out); more than #{@max_ids} is refused."
  @spec by_ids(binary(), binary(), [binary()]) ::
          {:ok, [map()]} | {:error, {:invalid_params, map()}}
  def by_ids(_org, _mission, ids) when length(ids) > @max_ids,
    do: {:error, {:invalid_params, %{"ids" => "at most #{@max_ids}"}}}

  def by_ids(org, mission, ids) do
    case Spacecraft.display_names(org, mission, Enum.uniq(ids), scid: true) do
      {:ok, rows} -> {:ok, rows}
      {:error, _bounds} -> {:error, {:invalid_params, %{"ids" => "must be spacecraft ids"}}}
    end
  end

  @doc "The names of the spacecraft that hold `scids` (unknown ones are left out); more than #{@max_ids} is refused."
  @spec by_scids(binary(), binary(), [non_neg_integer()]) ::
          {:ok, [map()]} | {:error, {:invalid_params, map()}}
  def by_scids(_org, _mission, scids) when length(scids) > @max_ids,
    do: {:error, {:invalid_params, %{"scids" => "at most #{@max_ids}"}}}

  def by_scids(org, mission, scids) do
    names =
      org
      |> Directory.spacecraft_by_scids(mission, scids)
      |> Map.values()
      |> Enum.sort_by(& &1.scid)
      |> Enum.map(&name/1)

    {:ok, names}
  end

  @doc """
  One page of the active spacecraft whose name contains `q` (any case) or whose SCID starts with
  it, by name then id: `%{names, matched, next_cursor}`. `limit` 1-50 (default 20); `matched`
  counts every match, so a picker can say "20 of 312".
  """
  @spec search(binary(), binary(), binary(), keyword()) ::
          {:ok, %{names: [map()], matched: non_neg_integer(), next_cursor: binary() | nil}}
          | {:error, :invalid_cursor}
  def search(org, mission, q, opts) do
    with {:ok, page} <- Directory.search_spacecraft(org, mission, [q: q] ++ opts) do
      {:ok,
       %{
         names: Enum.map(page.spacecraft, &name/1),
         matched: page.matched,
         next_cursor: page.next_cursor
       }}
    end
  end

  defp name(ref), do: %{"id" => ref.spacecraft_id, "name" => ref.display_name, "scid" => ref.scid}
end
