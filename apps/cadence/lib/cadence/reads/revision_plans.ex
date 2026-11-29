defmodule Cadence.Reads.RevisionPlans do
  @moduledoc """
  The one per-node cache of what a revision's compiled plans yield (#1228). A revision's plans never
  change, so whatever a reader derives from them is built once per node and kept here, in one ETS
  table owned by this process, **one row per revision** `{organization, mission, revision}` holding that
  revision's **views** (`%{view => value}`).

    * `monitoring/3`: the revision's decoded monitoring entries and the same grouped by parameter
      (`%{entries: [entry], by_parameter: %{parameter_id => [entry]}}`): **one fetch and one decode**,
      whoever asks (`MonitoredParameters`, `LimitBands`), and a batch of revisions is read in one
      statement.
    * `view/5`: any other view a reader builds from the revision (`MonitoredParameters`' summary,
      `DerivedPoints`' points), kept under its name beside the others.

  **Sizing (measured, #1264):** a cached monitoring revision (decoded entries, the same by parameter and
  the summary) is about 2.2 KB per monitored parameter (22.8 KB at 10 parameters, 225 KB at 100, 1.13 MB
  at 500), so the 64 MiB default holds about fifty 500-parameter revisions, or a few of
  several thousand parameters; derived points are small beside it.

  **One bound, one eviction (#1264):** the table is bounded by **memory**, not by a count of
  revisions: when it holds more than `max_bytes/0` (default #{64} MiB, `config :cadence,
  :revision_plans_max_bytes`) the **least recently read** revisions leave, all of a revision's views
  together, never the one just written. A hit refreshes the row's recency in place (a public table, one
  `:ets.update_element`, no message), so the revision every read asks for stays however many other
  tenants' revisions are built around it. A view whose build says `:skip` (a plan not yet visible,
  which a moment later may be) is answered but not kept. Without the process (a unit test that
  doesn't start the application) every read builds.
  """

  use GenServer

  alias Cadence.MissionModels
  alias Cadence.SemanticRuntime.PlanDecoder

  @table __MODULE__
  @default_max_bytes 64 * 1024 * 1024

  @type monitoring :: %{entries: [map()], by_parameter: %{optional(binary()) => [map()]}}

  @doc """
  The monitoring plan of each of `revision_ids` (a revision with none stored is left out), the ones not
  kept read in one statement and decoded once.
  """
  @spec monitoring(binary() | nil, binary(), [binary()]) :: %{binary() => monitoring()}
  def monitoring(_organization_id, _mission_id, []), do: %{}

  def monitoring(organization_id, mission_id, revision_ids) do
    {kept, missing} =
      revision_ids
      |> Enum.uniq()
      |> Enum.map(&{&1, lookup({organization_id, mission_id, &1}, :monitoring)})
      |> Enum.split_with(fn {_revision, view} -> view != :error end)

    built =
      organization_id
      |> MissionModels.fetch_monitoring_plans(mission_id, Enum.map(missing, &elem(&1, 0)))
      |> Map.new(fn {revision_id, plan} -> {revision_id, decode(plan)} end)

    keep(
      Enum.map(built, fn {revision_id, view} ->
        {{organization_id, mission_id, revision_id}, :monitoring, view}
      end)
    )

    kept
    |> Map.new(fn {revision, {:ok, view}} -> {revision, view} end)
    |> Map.merge(built)
  end

  @doc """
  The `view` of a revision, built once by `build` (`{:cache, value}` kept, `{:skip, value}` answered
  and not kept).
  """
  @spec view(binary() | nil, binary(), binary(), atom(), (-> {:cache | :skip, term()})) :: term()
  def view(organization_id, mission_id, revision_id, view, build) do
    key = {organization_id, mission_id, revision_id}

    case lookup(key, view) do
      {:ok, value} ->
        value

      :error ->
        case build.() do
          {:cache, value} ->
            keep([{key, view, value}])
            value

          {:skip, value} ->
            value
        end
    end
  end

  defp decode(plan) do
    entries = %{monitoring: plan} |> PlanDecoder.decode() |> Map.fetch!(:monitoring)
    %{entries: entries, by_parameter: Enum.group_by(entries, & &1.parameter_id)}
  end

  # A hit refreshes the row's recency (the eviction is least recently read).
  defp lookup(key, view) do
    with table when table != :undefined <- :ets.whereis(@table),
         [{^key, _at, views}] <- :ets.lookup(table, key),
         {:ok, value} <- Map.fetch(views, view) do
      :ets.update_element(table, key, {2, System.monotonic_time()})
      {:ok, value}
    else
      _missing -> :error
    end
  end

  @doc "The most memory the cache may hold, in bytes."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Application.get_env(:cadence, :revision_plans_max_bytes, @default_max_bytes)

  defp keep([]), do: :ok

  defp keep(puts) do
    if :ets.whereis(@table) != :undefined, do: GenServer.cast(__MODULE__, {:put, puts})
    :ok
  end

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    # Public: a reader refreshes a hit's recency in place; only this process inserts and deletes.
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      read_concurrency: true,
      write_concurrency: true
    ])

    {:ok, %{}}
  end

  @impl true
  def handle_cast({:put, puts}, state) do
    now = System.monotonic_time()

    Enum.each(puts, fn {key, view, value} ->
      views =
        case :ets.lookup(@table, key) do
          [{^key, _at, views}] -> views
          [] -> %{}
        end

      :ets.insert(@table, {key, now, Map.put(views, view, value)})
    end)

    evict(Enum.map(puts, &elem(&1, 0)))

    {:noreply, state}
  end

  # Least recently read first, until the table fits; the rows just written stay.
  defp evict(keep) do
    if bytes() > max_bytes() do
      @table
      |> :ets.select([{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
      |> Enum.reject(fn {key, _at} -> key in keep end)
      |> Enum.sort_by(&elem(&1, 1))
      |> Enum.map(&elem(&1, 0))
      |> drop_until_fits()
    end

    :ok
  end

  defp drop_until_fits([]), do: :ok

  defp drop_until_fits([key | older_first]) do
    :ets.delete(@table, key)
    if bytes() > max_bytes(), do: drop_until_fits(older_first), else: :ok
  end

  defp bytes, do: :ets.info(@table, :memory) * :erlang.system_info(:wordsize)
end
