defmodule Cadence.Platform.Architecture.AreaMap do
  @moduledoc """
  The checked-in area map (ADR-026 section 8) and the direction table it is checked against.

  `priv/architecture/area_map.exs` evaluates to `%{"<Namespace>.<Feature>" => {area, role}}`, one
  entry per feature (the key is `Layer.feature_key/1`: an area or Platform feature).

  The map is the source the areas rules read; this module loads it, validates its values and holds
  the allowed matrix of ADR-026 section 2 as amended by X0 (D-2).
  """

  @areas ~w(platform mission_runtime models fleet data_connections ground_network contacts
            contact_planning commanding telemetry attention workspace)a
  @roles ~w(authoring orchestration runtime read platform)a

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
  @type entry :: {area(), role()}
  @type role :: :authoring | :orchestration | :runtime | :read | :platform
  @type t :: %{String.t() => entry()}

  # The fleet directory (ADR-026 section 4): the sanctioned cross-area read. Its top module and
  # `Contracts` may be referenced from any area, and its two views are the only fleet tables other
  # areas' SQL may read. The DB node enforces the views side from `directory_views/0`.
  @directory_features ["Cadence.Fleet.Directory"]
  @directory_views [
    {"fleet", "fleet_spacecraft_directory"},
    {"fleet", "fleet_source_endpoint_directory"}
  ]

  @relative_path "apps/cadence_platform/priv/architecture/area_map.exs"

  @spec areas() :: [area()]
  def areas, do: @areas

  @spec roles() :: [role()]
  def roles, do: @roles

  @doc "The areas `area` may depend on, besides itself, by the section 2 matrix."
  @spec allowed(area()) :: [area()]
  def allowed(area), do: Map.fetch!(@allowed, area)

  @doc "The namespace of an area app (`Cadence.<namespace>.<Feature>`)."
  @spec namespace(area()) :: String.t()
  def namespace(area), do: Map.fetch!(@namespaces, area)

  @doc "The area whose namespace is `namespace`, or nil."
  @spec area_of_namespace(String.t()) :: area() | nil
  def area_of_namespace(namespace),
    do: Enum.find_value(@namespaces, fn {area, ns} -> if ns == namespace, do: area end)

  @doc "`{area, role}` of an entry."
  @spec area_role(entry()) :: {area(), role()}
  def area_role({area, role}), do: {area, role}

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

  @doc "One message per entry whose key, area or role is not valid; sorted."
  @spec invalid_entries(term()) :: [String.t()]
  def invalid_entries(map) when is_map(map) do
    shape =
      for {key, value} <- map, not valid_entry?(key, value) do
        "area map entry #{inspect(key)} => #{inspect(value)} is not {area, role} " <>
          "(areas: #{Enum.join(@areas, ", ")}; roles: #{Enum.join(@roles, ", ")})"
      end

    Enum.sort(shape ++ namespace_problems(map))
  end

  def invalid_entries(_),
    do: ["the area map must evaluate to a map of feature key => {area, role}"]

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

  defp valid_entry?(key, {area, role}) when is_binary(key), do: area in @areas and role in @roles
  defp valid_entry?(_key, _value), do: false
end
