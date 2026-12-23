defmodule Cadence.Telemetry.PacketPoints do
  @moduledoc """
  The packet points of a binding-set generation, built once per node (QA-2301).

  A binding-set version is immutable, so the points its packet definitions produce
  (`PointCatalog.points_of_packets/1`) never change for `{organization, mission, binding set,
  version, content hash}` (the hash is the activation's: a set stored again under the same id and
  version with other content is another key). `PointCatalog.list_points/3` runs on the busiest reads (every alarm page, every
  sparkline, every live spacecraft push); it used to read the set's members and artifacts and expand a
  sample of each template every time. Now it reads the active activation and looks the generation up
  here, as `DerivedPoints` looks a revision up in `RevisionPlans`. A new activation names a new
  generation, so nothing needs invalidating; the newest #{16} generations are kept, in an ETS table
  owned by this process. A build that fails is answered and not kept. Without the process (a unit
  test that does not start the application) every read builds.
  """

  use GenServer

  @table __MODULE__
  @keep 16

  @doc """
  The packet points of a generation: the cached list, or `build.()` (`{:ok, points}` is kept,
  `{:error, _}` is answered as no points and not kept). An activation with no content hash is
  built each time.
  """
  @spec fetch(
          binary(),
          binary(),
          binary(),
          pos_integer(),
          binary() | nil,
          (-> {:ok, list()} | {:error, term()})
        ) :: list()
  def fetch(_org, _mission, _binding_set, _version, nil, build), do: built(nil, build.())

  def fetch(organization_id, mission_id, binding_set_id, version, content_sha256, build) do
    key = {organization_id, mission_id, binding_set_id, version, content_sha256}

    with table when table != :undefined <- :ets.whereis(@table),
         [{^key, _at, points}] <- :ets.lookup(table, key) do
      points
    else
      _missing -> built(key, build.())
    end
  end

  defp built(nil, {:ok, points}), do: points

  defp built(key, {:ok, points}) do
    if :ets.whereis(@table) != :undefined, do: GenServer.cast(__MODULE__, {:put, key, points})
    points
  end

  defp built(_key, {:error, _reason}), do: []

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
    {:ok, %{}}
  end

  @impl true
  def handle_cast({:put, key, points}, state) do
    :ets.insert(@table, {key, System.monotonic_time(), points})

    @table
    |> :ets.tab2list()
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.drop(@keep)
    |> Enum.each(&:ets.delete(@table, elem(&1, 0)))

    {:noreply, state}
  end
end
