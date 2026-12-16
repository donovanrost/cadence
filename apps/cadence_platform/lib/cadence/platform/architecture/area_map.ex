defmodule Cadence.Platform.Architecture.AreaMap do
  @moduledoc """
  The checked-in area map (ADR-026 section 8) and the direction table it is checked against.

  `priv/architecture/area_map.exs` evaluates to `%{"<Namespace>.<Feature>" => entry}`, one entry
  per feature (the key is `Layer.feature_key/1`: a plane or Platform feature today, an area
  feature once its extraction node has moved it). An entry is `{area, role}` or, while the feature
  has not reached its final name, `{area, role, target}`:

    * `target` is the final `"<Area namespace>.<Feature>"` (X0 design section 2.6); the move tool
      rewrites the key to it and drops the third element;
    * `:dissolve` is the target of the Control wiring features, whose area is the pseudo-area
      `:wiring` until W1 splits them per area.

  The map is the source the areas rules read; this module loads it, validates its values and holds
  the allowed matrix of ADR-026 section 2 as amended by X0 (D-2).
  """

  @areas ~w(platform mission_runtime models fleet data_connections ground_network contacts
            contact_planning commanding telemetry attention workspace)a
  @roles ~w(authoring orchestration runtime read platform)a

  # The pseudo-area of the wiring features (`Control.Application`, `Supervisor`, `Composition`,
  # `ProcessNamespace`) that start processes of every area. It may depend on any area and any area
  # may reference it; W1 removes it.
  @wiring :wiring

  @namespaces %{
    platform: "Platform",
    mission_runtime: "MissionRuntime",
    models: "Models",
    fleet: "Fleet",
    data_connections: "DataConnections",
    ground_network: "GroundNetwork",
    contacts: "Contacts",
    contact_planning: "ContactPlanning",
    commanding: "Commanding",
    telemetry: "Telemetry",
    attention: "Attention",
    workspace: "Workspace"
  }

  # ADR-026 section 2 / DAG node AM1, amended by X0 (D-2): `commanding` may depend on `telemetry`
  # (command verifiers read telemetry points) and `contacts` on `data_connections` (settlement
  # reads the source watermark). `attention` (its top module and Contracts) and `mission_runtime`
  # (for runtime plug-ins) are added per edge by `Cadence.Platform.Architecture.Areas`.
  @allowed %{
    platform: [],
    mission_runtime: [:platform],
    attention: [:platform],
    models: [:platform],
    data_connections: [:platform],
    fleet: [:platform, :models, :mission_runtime],
    ground_network: [:platform, :models, :fleet, :mission_runtime],
    contacts: [:platform, :fleet, :ground_network, :data_connections, :mission_runtime],
    contact_planning: [:platform, :fleet, :ground_network, :contacts],
    commanding: [
      :platform,
      :models,
      :fleet,
      :ground_network,
      :contacts,
      :telemetry,
      :mission_runtime
    ],
    telemetry: [:platform, :models, :fleet, :data_connections, :mission_runtime],
    workspace: @areas
  }

  @type area ::
          :platform
          | :mission_runtime
          | :models
          | :fleet
          | :data_connections
          | :ground_network
          | :contacts
          | :contact_planning
          | :commanding
          | :telemetry
          | :attention
          | :workspace
  @type target :: String.t() | :dissolve
  @type entry :: {area() | :wiring, role()} | {area() | :wiring, role(), target()}
  @type role :: :authoring | :orchestration | :runtime | :read | :platform
  @type t :: %{String.t() => entry()}

  # The fleet directory (ADR-026 section 4): the sanctioned cross-area read. Its top module and
  # `Contracts` may be referenced from any area, and its two views are the only fleet tables other
  # areas' SQL may read. The DB node enforces the views side from `directory_views/0`.
  @directory_features ["Cadence.Management.FleetDirectory", "Cadence.Fleet.Directory"]
  @directory_views [
    {"management", "fleet_spacecraft_directory"},
    {"management", "fleet_source_endpoint_directory"}
  ]

  @relative_path "apps/cadence_platform/priv/architecture/area_map.exs"

  @spec areas() :: [area()]
  def areas, do: @areas

  @spec roles() :: [role()]
  def roles, do: @roles

  @doc "The areas `area` may depend on, besides itself, by the section 2 matrix."
  @spec allowed(area()) :: [area()]
  def allowed(area), do: Map.fetch!(@allowed, area)

  @doc "The pseudo-area of the wiring features."
  @spec wiring() :: :wiring
  def wiring, do: @wiring

  @doc "The namespace of an area app (`Cadence.<namespace>.<Feature>`)."
  @spec namespace(area()) :: String.t()
  def namespace(area), do: Map.fetch!(@namespaces, area)

  @doc "The area whose namespace is `namespace`, or nil."
  @spec area_of_namespace(String.t()) :: area() | nil
  def area_of_namespace(namespace),
    do: Enum.find_value(@namespaces, fn {area, ns} -> if ns == namespace, do: area end)

  @doc "`{area, role}` of an entry, whatever its shape."
  @spec area_role(entry()) :: {area() | :wiring, role()}
  def area_role({area, role}), do: {area, role}
  def area_role({area, role, _target}), do: {area, role}

  @doc "The target of an entry, or nil when it has reached its final name."
  @spec target(entry()) :: target() | nil
  def target({_area, _role}), do: nil
  def target({_area, _role, target}), do: target

  @doc "The entries that have not reached their target yet (the pending count of the check)."
  @spec pending(t()) :: [String.t()]
  def pending(map), do: for({key, entry} <- map, target(entry) != nil, do: key) |> Enum.sort()

  @doc "The features still mapped to the `:wiring` pseudo-area."
  @spec wiring_features(t()) :: [String.t()]
  def wiring_features(map),
    do: for({key, entry} <- map, elem(entry, 0) == @wiring, do: key) |> Enum.sort()

  @doc """
  The strict ratchet (X0 design section 10.4): `priv/architecture/area_policy.exs` evaluates to
  `%{strict_areas: [area]}`. Cross-area, role and cycle findings whose source area is listed fail
  the check; the others are information. An extraction node adds its area; AZ makes all strict.
  """
  @spec strict_areas(Path.t()) :: [area()]
  def strict_areas(repo_root) do
    path = Path.join([repo_root, "apps/cadence_platform/priv/architecture/area_policy.exs"])

    if File.exists?(path) do
      {policy, _bindings} = Code.eval_file(path)
      Map.get(policy, :strict_areas, [])
    else
      []
    end
  end

  @doc "Whether `feature` (`Layer.Feature`) is the fleet directory, whose views any area may read in SQL."
  @spec directory_feature?(String.t() | nil) :: boolean()
  def directory_feature?(feature) when is_binary(feature),
    do: ("Cadence." <> feature) in @directory_features

  def directory_feature?(_feature), do: false

  @doc "Whether `module` is the fleet directory's top module or one of its `Contracts`."
  @spec directory_module?(String.t()) :: boolean()
  def directory_module?(module) when is_binary(module) do
    Enum.any?(@directory_features, fn feature ->
      module == feature or String.starts_with?(module, feature <> ".Contracts.")
    end)
  end

  @doc """
  The fleet directory's views as `{schema, view}`: the only fleet tables an area other than Fleet
  may read in SQL (ADR-026 section 4).
  """
  @spec directory_views() :: [{String.t(), String.t()}]
  def directory_views, do: @directory_views

  @doc "The map's path under the repository root."
  @spec path(Path.t()) :: Path.t()
  def path(repo_root), do: Path.join(repo_root, @relative_path)

  @doc "Evaluates the map file under `repo_root`."
  @spec load!(Path.t()) :: t()
  def load!(repo_root) do
    {map, _bindings} = Code.eval_file(path(repo_root))
    map
  end

  @doc "One message per entry whose key, area, role or target is not valid; sorted."
  @spec invalid_entries(term()) :: [String.t()]
  def invalid_entries(map) when is_map(map) do
    shape =
      for {key, value} <- map, not valid_entry?(key, value) do
        "area map entry #{inspect(key)} => #{inspect(value)} is not {area, role} or " <>
          "{area, role, target} (areas: #{Enum.join(@areas ++ [@wiring], ", ")}; " <>
          "roles: #{Enum.join(@roles, ", ")}; target: \"<Namespace>.<Feature>\" of the area, " <>
          "or :dissolve)"
      end

    Enum.sort(shape ++ namespace_problems(map) ++ duplicate_targets(map))
  end

  def invalid_entries(_),
    do: [
      "the area map must evaluate to a map of feature key => {area, role} or {area, role, target}"
    ]

  # A key in an area namespace must be mapped to that area.
  defp namespace_problems(map) do
    for {key, entry} <- map,
        valid_entry?(key, entry),
        [namespace, _feature] <- [String.split(key, ".", parts: 2)],
        area = area_of_namespace(namespace),
        area != :platform,
        elem(entry, 0) != area do
      "area map entry #{inspect(key)} is in the #{namespace} namespace but mapped to " <>
        "#{elem(entry, 0)}: a move did not update the map"
    end
  end

  defp duplicate_targets(map) do
    for {target, keys} <-
          Enum.group_by(
            for({key, entry} <- map, is_binary(target(entry)), do: {target(entry), key}),
            &elem(&1, 0),
            &elem(&1, 1)
          ),
        length(keys) > 1 do
      "area map targets must be unique: #{inspect(target)} is the target of " <>
        Enum.join(Enum.sort(keys), ", ")
    end
  end

  defp valid_entry?(key, {area, role}) when is_binary(key),
    do: valid_area?(area) and role in @roles

  defp valid_entry?(key, {area, role, target}) when is_binary(key),
    do: valid_area?(area) and role in @roles and valid_target?(area, target)

  defp valid_entry?(_key, _value), do: false

  defp valid_area?(area), do: area in @areas or area == @wiring

  defp valid_target?(:wiring, :dissolve), do: true

  defp valid_target?(area, target) when is_binary(target) and area in @areas do
    String.starts_with?(target, Map.fetch!(@namespaces, area) <> ".") and
      match?([_, _], String.split(target, "."))
  end

  defp valid_target?(_area, _target), do: false
end
