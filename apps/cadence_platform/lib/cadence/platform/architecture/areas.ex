defmodule Cadence.Platform.Architecture.Areas do
  @moduledoc """
  The areas section of the architecture check (ADR-026 sections 2, 3 and 8), over the same compiled
  graph the surface rule uses.

  Every production file belongs to a feature (`Layer.feature_key/1`) and the area map gives each
  feature `{area, role}`. Findings, by kind:

    * `:unmapped`: a feature of the graph with no map entry, a map entry whose feature no longer
      exists, or an invalid entry. Always blocking.
    * `:area_edge`: a reference from one feature to a feature of another area that the allowed
      matrix (`AreaMap.allowed/1`) does not permit. Two additions to the matrix, both per edge:
      any area may reference `attention`'s top module and `Contracts` (to implement its source
      behaviour), and any area's runtime plug-in (a module with a `Runtime` namespace segment under
      its feature) may reference `mission_runtime`. One finding per (source feature, sink feature),
      weighted by the number of referencing files.
    * `:role_edge`: a reference that breaks a role rule: `authoring` referencing `runtime`; a
      `runtime` feature referencing anything but `mission_runtime`, `platform`, a `Contracts` module
      or a runtime feature of its own area; a `read` feature referenced by a non-`read` feature.
    * `:area_cycle`: a strongly connected component of more than one area in the graph of all
      cross-area references.

  The fleet directory (`AreaMap.directory_module?/1`: `Cadence.Management.FleetDirectory`, later
  `Cadence.Fleet.Directory`, and its `Contracts`, ADR-026 section 4) is the one identity read any
  area may make: references to it are neither area edges nor part of a cycle.

  The pseudo-area `:wiring` (the Control wiring features until W1 splits them) may reference every
  area and be referenced by every area; its edges are neither area edges nor part of a cycle.

  Everything but `:unmapped` is informational unless `--areas-strict` is given, or the finding's
  source area is on the strict ratchet (`AreaMap.strict_areas/1`, X0 design section 10.4).
  """

  alias Cadence.Platform.Architecture.{AreaMap, Layer}

  @type finding :: %{
          required(:kind) => :unmapped | :area_edge | :role_edge | :area_cycle,
          required(:source) => String.t(),
          required(:sink) => String.t(),
          required(:weight) => non_neg_integer(),
          optional(:source_area) => atom() | [atom()],
          required(:message) => String.t()
        }

  @fix "fix: move the decision, add a Contracts type, or register a behaviour the downstream " <>
         "area implements (ADR-026 section 2)"

  @doc """
  `graph` is path => %{sink path => label} and `modules` is path => primary module, as for
  `DependencyBoundary.analyze/3`; `map` is the area map.
  """
  @spec analyze(map(), %{String.t() => String.t()}, map()) :: %{
          unmapped: [finding()],
          area_edge: [finding()],
          role_edge: [finding()],
          area_cycle: [finding()]
        }
  def analyze(graph, modules, raw_map) do
    features = features(modules)
    map = Map.new(raw_map, fn {key, entry} -> {key, normalize(entry)} end)
    edges = feature_edges(graph, modules, features, map)

    %{
      unmapped: unmapped(features, raw_map),
      area_edge: area_edges(edges),
      role_edge: role_edges(edges),
      area_cycle: cycles(edges)
    }
  end

  @doc """
  The findings that fail the check: `:unmapped`; all the others with `strict`; and, on the strict
  ratchet, the cross-area, role and cycle findings whose source area is in `strict_areas`.
  """
  @spec blocking(map(), boolean(), [atom()]) :: [finding()]
  def blocking(result, strict, strict_areas \\ []) do
    kinds = if strict, do: [:unmapped, :area_edge, :role_edge, :area_cycle], else: [:unmapped]

    ratchet =
      for kind <- [:area_edge, :role_edge, :area_cycle],
          kind not in kinds,
          finding <- Map.fetch!(result, kind),
          on_ratchet?(finding, strict_areas),
          do: finding

    Enum.flat_map(kinds, &Map.fetch!(result, &1)) ++ ratchet
  end

  defp on_ratchet?(%{source_area: areas}, strict_areas) when is_list(areas),
    do: Enum.any?(areas, &(&1 in strict_areas))

  defp on_ratchet?(%{source_area: area}, strict_areas), do: area in strict_areas
  defp on_ratchet?(_finding, _strict_areas), do: false

  @doc "The pending-targets line: entries with a third element and features still in `:wiring`."
  @spec pending_summary(AreaMap.t()) :: String.t()
  def pending_summary(map) do
    "Architecture area targets: #{length(AreaMap.pending(map))} features pending their target, " <>
      "#{length(AreaMap.wiring_features(map))} wiring features pending W1."
  end

  @doc "The summary line: counts after the existing boundary counts."
  @spec summary(map()) :: String.t()
  def summary(result) do
    "Architecture areas: #{length(result.area_edge)} cross-area edges, " <>
      "#{length(result.role_edge)} role edges, #{length(result.area_cycle)} cycles, " <>
      "#{length(result.unmapped)} unmapped features."
  end

  defp normalize({_area, _role} = entry), do: entry
  defp normalize({area, role, _target}), do: {area, role}
  defp normalize(other), do: other

  defp features(modules) do
    modules
    |> Map.values()
    |> Enum.map(&Layer.feature_key/1)
    |> Enum.reject(&is_nil/1)
    |> MapSet.new()
  end

  defp unmapped(features, map) do
    missing =
      for feature <- features, not Map.has_key?(map, feature) do
        finding(
          :unmapped,
          feature,
          "(area map)",
          0,
          "unmapped feature #{feature}: add it to priv/architecture/area_map.exs with its " <>
            "{area, role}"
        )
      end

    stale =
      for {feature, _} <- map, not MapSet.member?(features, feature) do
        finding(
          :unmapped,
          feature,
          "(area map)",
          0,
          "area map entry #{feature} names no feature: remove it from " <>
            "priv/architecture/area_map.exs"
        )
      end

    invalid =
      for message <- AreaMap.invalid_entries(map),
          do: finding(:unmapped, "(area map)", "(area map)", 0, message)

    Enum.sort_by(missing ++ stale ++ invalid, & &1.message)
  end

  # One entry per referencing file edge between two mapped features of different features.
  defp feature_edges(graph, modules, features, map) do
    for {source, sinks} <- graph,
        {sink, _label} <- sinks,
        source_module = Map.get(modules, source),
        sink_module = Map.get(modules, sink),
        source_module != nil and sink_module != nil,
        source_feature = Layer.feature_key(source_module),
        sink_feature = Layer.feature_key(sink_module),
        source_feature != nil and sink_feature != nil and source_feature != sink_feature,
        MapSet.member?(features, source_feature) and MapSet.member?(features, sink_feature),
        {source_area, source_role} <- [Map.get(map, source_feature)],
        {sink_area, sink_role} <- [Map.get(map, sink_feature)] do
      %{
        source: source_feature,
        sink: sink_feature,
        source_module: source_module,
        sink_module: sink_module,
        source_area: source_area,
        source_role: source_role,
        sink_area: sink_area,
        sink_role: sink_role
      }
    end
  end

  defp area_edges(edges) do
    edges
    |> Enum.filter(&(&1.source_area != &1.sink_area and not area_allowed?(&1)))
    |> Enum.group_by(&{&1.source, &1.sink})
    |> Enum.map(fn {{source, sink}, [edge | _] = group} ->
      finding(
        :area_edge,
        source,
        sink,
        length(group),
        "area edge: #{source} (#{edge.source_area}) -> #{sink} (#{edge.sink_area}), " <>
          "#{length(group)} file(s); #{edge.source_area} may depend on " <>
          "#{allowed_text(edge.source_area)}; #{@fix}"
      )
      |> Map.put(:source_area, edge.source_area)
    end)
    |> Enum.sort_by(& &1.message)
  end

  defp allowed_text(area) do
    case AreaMap.allowed(area) do
      [] -> "nothing"
      areas -> Enum.join(areas, ", ")
    end
  end

  defp area_allowed?(%{sink_area: :wiring}), do: true
  defp area_allowed?(%{source_area: :wiring}), do: true
  defp area_allowed?(%{sink_area: :platform}), do: true
  defp area_allowed?(%{source_area: :platform}), do: false

  defp area_allowed?(%{sink_area: :attention, sink_module: module}),
    do: Layer.public_surface?(module)

  # The fleet directory (ADR-026 section 4) is the one identity read every area may make.
  defp area_allowed?(%{sink_module: module} = edge) do
    AreaMap.directory_module?(module) or area_allowed_by_matrix?(edge)
  end

  defp area_allowed_by_matrix?(%{sink_area: :mission_runtime} = edge) do
    plug_in?(edge.source_module) or :mission_runtime in AreaMap.allowed(edge.source_area)
  end

  defp area_allowed_by_matrix?(edge), do: edge.sink_area in AreaMap.allowed(edge.source_area)

  # A runtime plug-in: a module with a `Runtime` segment under its feature.
  defp plug_in?(module) do
    case String.split(module, ".") do
      ["Cadence", _layer, _feature, "Runtime" | _] -> true
      _ -> false
    end
  end

  defp role_edges(edges) do
    for(
      edge <- edges,
      :wiring not in [edge.source_area, edge.sink_area],
      rule <- role_rules(edge),
      do: {rule, edge}
    )
    |> Enum.group_by(fn {rule, edge} -> {rule, edge.source, edge.sink} end)
    |> Enum.map(fn {{rule, source, sink}, [{_, edge} | _] = group} ->
      finding(
        :role_edge,
        source,
        sink,
        length(group),
        "role edge: #{rule_text(rule)}: #{source} (#{edge.source_role}) -> #{sink} " <>
          "(#{edge.sink_role}), #{length(group)} file(s); #{@fix}"
      )
      |> Map.put(:source_area, edge.source_area)
    end)
    |> Enum.sort_by(& &1.message)
  end

  defp role_rules(edge) do
    Enum.filter([:authoring_runtime, :runtime_reach, :read_referenced], &violates?(&1, edge))
  end

  defp violates?(:authoring_runtime, edge),
    do: edge.source_role == :authoring and edge.sink_role == :runtime

  defp violates?(:read_referenced, edge),
    do: edge.sink_role == :read and edge.source_role != :read

  defp violates?(:runtime_reach, %{source_role: :runtime} = edge) do
    not (edge.sink_area in [:mission_runtime, :platform] or Layer.contracts?(edge.sink_module) or
           (edge.sink_area == edge.source_area and edge.sink_role == :runtime))
  end

  defp violates?(:runtime_reach, _edge), do: false

  defp rule_text(:authoring_runtime), do: "authoring must not reference runtime"

  defp rule_text(:runtime_reach),
    do:
      "runtime may reference only mission_runtime, platform, Contracts or its own area's runtime"

  defp rule_text(:read_referenced), do: "a read feature must not be referenced by a non-read one"

  defp cycles(edges) do
    graph =
      edges
      |> Enum.filter(
        &(&1.source_area != &1.sink_area and not AreaMap.directory_module?(&1.sink_module) and
            :wiring not in [&1.source_area, &1.sink_area])
      )
      |> Enum.reduce(%{}, fn edge, acc ->
        acc
        |> Map.update(
          edge.source_area,
          MapSet.new([edge.sink_area]),
          &MapSet.put(&1, edge.sink_area)
        )
        |> Map.put_new(edge.sink_area, MapSet.new())
      end)

    graph
    |> strongly_connected()
    |> Enum.filter(&(length(&1) > 1))
    |> Enum.map(&Enum.sort/1)
    |> Enum.sort()
    |> Enum.map(fn component ->
      names = Enum.join(component, ", ")

      finding(
        :area_cycle,
        names,
        names,
        length(component),
        "area cycle: #{names} depend on each other; break it by moving the decision to the " <>
          "upstream area, adding a Contracts type, or registering a behaviour the downstream " <>
          "area implements (ADR-026 section 2)"
      )
      |> Map.put(:source_area, component)
    end)
  end

  # Tarjan's algorithm over `%{node => MapSet of successors}`.
  defp strongly_connected(graph) do
    state = %{index: 0, stack: [], on_stack: MapSet.new(), indices: %{}, lows: %{}, found: []}

    graph
    |> Map.keys()
    |> Enum.sort()
    |> Enum.reduce(state, fn node, state ->
      if Map.has_key?(state.indices, node), do: state, else: visit(node, graph, state)
    end)
    |> Map.fetch!(:found)
  end

  defp visit(node, graph, state) do
    state = %{
      state
      | index: state.index + 1,
        stack: [node | state.stack],
        on_stack: MapSet.put(state.on_stack, node),
        indices: Map.put(state.indices, node, state.index),
        lows: Map.put(state.lows, node, state.index)
    }

    state =
      graph
      |> Map.fetch!(node)
      |> Enum.sort()
      |> Enum.reduce(state, fn next, state -> step(node, next, graph, state) end)

    if state.lows[node] == state.indices[node], do: pop_component(node, state), else: state
  end

  defp step(node, next, graph, state) do
    cond do
      not Map.has_key?(state.indices, next) ->
        state = visit(next, graph, state)
        low = min(state.lows[node], state.lows[next])
        %{state | lows: Map.put(state.lows, node, low)}

      MapSet.member?(state.on_stack, next) ->
        low = min(state.lows[node], state.indices[next])
        %{state | lows: Map.put(state.lows, node, low)}

      true ->
        state
    end
  end

  defp pop_component(root, state) do
    {component, rest} = pop(state.stack, root, [])

    %{
      state
      | stack: rest,
        on_stack: Enum.reduce(component, state.on_stack, &MapSet.delete(&2, &1)),
        found: [component | state.found]
    }
  end

  defp pop([root | rest], root, acc), do: {[root | acc], rest}
  defp pop([node | rest], root, acc), do: pop(rest, root, [node | acc])

  defp finding(kind, source, sink, weight, message) do
    %{kind: kind, source: source, sink: sink, weight: weight, message: message}
  end
end
