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

  **One bound, one eviction:** the newest #{16} *revisions* are kept (all of a revision's views leave
  together), by recency of writing. A view whose build says `:skip` (a plan not yet visible, which a
  moment later may be) is answered but not kept. Without the process (a unit test that doesn't start
  the application) every read builds.
  """

  use GenServer

  alias Cadence.Management.MissionModels
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Semantics.PlanDecoder

  @table __MODULE__
  @keep 16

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
    entries =
      %{monitoring: plan}
      |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())
      |> Map.fetch!(:monitoring)

    %{entries: entries, by_parameter: Enum.group_by(entries, & &1.parameter_id)}
  end

  defp lookup(key, view) do
    with table when table != :undefined <- :ets.whereis(@table),
         [{^key, _at, views}] <- :ets.lookup(table, key),
         {:ok, value} <- Map.fetch(views, view) do
      {:ok, value}
    else
      _missing -> :error
    end
  end

  defp keep([]), do: :ok

  defp keep(puts) do
    if :ets.whereis(@table) != :undefined, do: GenServer.cast(__MODULE__, {:put, puts})
    :ok
  end

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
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

    @table
    |> :ets.tab2list()
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.drop(@keep)
    |> Enum.each(&:ets.delete(@table, elem(&1, 0)))

    {:noreply, state}
  end
end
