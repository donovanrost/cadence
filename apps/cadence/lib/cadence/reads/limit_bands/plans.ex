defmodule Cadence.Reads.LimitBands.Plans do
  @moduledoc """
  The monitoring entries of revisions, by parameter (`%{revision_id => %{parameter_id => [entry]}}`),
  for the limit bands (#1127). A revision's plan never changes, so a decoded plan is kept per node
  in an ETS table owned by this process (the newest #{16} revisions, the shape `MonitoredParameters`
  uses); the revisions not kept are read in **one** statement and decoded once. Without the process
  (a unit test that doesn't start the application) every read builds them.
  """

  use GenServer

  alias Cadence.MissionModels
  alias Cadence.SemanticRuntime.PlanDecoder

  @table __MODULE__
  @keep 16

  @spec fetch(binary(), binary(), [binary()]) :: %{binary() => %{binary() => [map()]}}
  def fetch(_organization_id, _mission_id, []), do: %{}

  def fetch(organization_id, mission_id, revision_ids) do
    {kept, missing} = split(mission_id, Enum.uniq(revision_ids))

    built =
      organization_id
      |> MissionModels.fetch_monitoring_plans(mission_id, missing)
      |> Map.new(fn {revision_id, plan} -> {revision_id, by_parameter(plan)} end)

    keep(mission_id, built)
    Map.merge(kept, built)
  end

  defp by_parameter(plan) do
    %{monitoring: plan}
    |> PlanDecoder.decode()
    |> Map.fetch!(:monitoring)
    |> Enum.group_by(& &1.parameter_id)
  end

  defp split(mission_id, revision_ids) do
    {kept, missing} =
      case :ets.whereis(@table) do
        :undefined -> {[], revision_ids}
        _table -> Enum.split_with(revision_ids, &(lookup(mission_id, &1) != nil))
      end

    {Map.new(kept, &{&1, lookup(mission_id, &1)}), missing}
  end

  defp lookup(mission_id, revision_id) do
    case :ets.lookup(@table, {mission_id, revision_id}) do
      [{_key, _at, entries}] -> entries
      [] -> nil
    end
  end

  defp keep(_mission_id, built) when built == %{}, do: :ok

  defp keep(mission_id, built) do
    if :ets.whereis(@table) != :undefined,
      do: GenServer.cast(__MODULE__, {:put, mission_id, built})

    :ok
  end

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
    {:ok, %{}}
  end

  @impl true
  def handle_cast({:put, mission_id, built}, state) do
    now = System.monotonic_time()

    Enum.each(built, fn {revision_id, entries} ->
      :ets.insert(@table, {{mission_id, revision_id}, now, entries})
    end)

    @table
    |> :ets.tab2list()
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.drop(@keep)
    |> Enum.each(&:ets.delete(@table, elem(&1, 0)))

    {:noreply, state}
  end
end
