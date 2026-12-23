defmodule CadenceWeb.Console.Workspace.InvalidationHints do
  @moduledoc """
  What a mission channel has to say in its next `invalidate` push (docs/apogee/api/realtime.md):
  the resources that changed, and for `telemetry` and `commanding` which spacecraft or command
  groups the changes were about.

  Hints within one window merge by union. A resource is unscoped (no entry in `scopes`) when any
  hint for it in the window was unscoped, or when the union names more than 50 ids: the
  client then refetches the whole read, which is never wrong, only less efficient.
  """

  @max_ids 50
  @scope_keys %{"telemetry" => "spacecraft_ids", "commanding" => "command_group_ids"}

  @typedoc "What a hint is about: everything, or these ids (spacecraft or command groups)."
  @type scope :: :all | {:ids, [binary()]}
  @opaque t :: %{optional(binary()) => :all | MapSet.t(binary())}

  @doc "The largest scope a push carries."
  @spec max_ids() :: pos_integer()
  def max_ids, do: @max_ids

  @spec new() :: t()
  def new, do: %{}

  @spec empty?(t()) :: boolean()
  def empty?(pending), do: pending == %{}

  @doc "Adds a hint for `resource`."
  @spec add(t(), binary(), scope()) :: t()
  def add(pending, resource, {:ids, [_ | _] = ids})
      when is_map_key(@scope_keys, resource) do
    case Map.get(pending, resource) do
      :all -> pending
      nil -> Map.put(pending, resource, capped(MapSet.new(ids)))
      known -> Map.put(pending, resource, capped(MapSet.union(known, MapSet.new(ids))))
    end
  end

  def add(pending, resource, _unscoped), do: Map.put(pending, resource, :all)

  @doc "The `invalidate` payload: sorted `resources` and the `scopes` of the scoped ones."
  @spec payload(t()) :: %{resources: [binary()], scopes: map()}
  def payload(pending) do
    scopes =
      for {resource, %MapSet{} = ids} <- pending, into: %{} do
        {resource, %{Map.fetch!(@scope_keys, resource) => ids |> MapSet.to_list() |> Enum.sort()}}
      end

    %{resources: pending |> Map.keys() |> Enum.sort(), scopes: scopes}
  end

  defp capped(ids), do: if(MapSet.size(ids) > @max_ids, do: :all, else: ids)
end
