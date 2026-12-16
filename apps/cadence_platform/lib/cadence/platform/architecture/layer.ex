defmodule Cadence.Platform.Architecture.Layer do
  @moduledoc """
  Classifies a module into an ADR-025 layer from its name, and holds the direction
  table and the public-surface test.

  A module's layer comes from, in order: the fixed composition list, the web
  namespace, and the `Cadence.<Layer>.` prefix. Nothing else classifies a module: a module
  with none of them is unclassified, which the checker fails on. The feature is the segment
  after the layer.
  """

  @prefixes %{
    "Management" => :management,
    "Control" => :control,
    "Data" => :data,
    "Platform" => :platform,
    "Reads" => :reads
  }

  # ADR-026 section 7: the area namespaces. A module `Cadence.<Area>.<Feature>` of an area app has
  # layer `:area`; which area, and which role, comes from the area map, never from the name.
  # `Platform` is both a legacy layer and an area. Library modules under these names (the catalog
  # package's `Cadence.Telemetry.PacketDefinition`) are not in the app graph the checker reads.
  @area_namespaces ~w(MissionRuntime Models Fleet DataConnections GroundNetwork Contacts
                      ContactPlanning Commanding Telemetry Attention Workspace)

  @planes [:management, :control, :data]
  @surface_sinks [:management, :control, :data, :platform, :area]

  # Area apps sit below the plane apps while those still hold modules, and an area app never
  # depends on a plane app; the direction between areas is the matrix of `AreaMap`.
  @allowed %{
    web: [:web, :reads, :management, :control, :data, :area, :platform, :library],
    reads: [:reads, :management, :control, :data, :area, :platform, :library],
    control: [:control, :management, :data, :area, :platform, :library],
    management: [:management, :area, :platform, :library],
    data: [:data, :area, :platform, :library],
    area: [:area, :platform, :library],
    platform: [:platform, :library],
    library: [:library]
  }

  @type layer ::
          :management
          | :control
          | :data
          | :platform
          | :reads
          | :area
          | :library
          | :web
          | :composition

  @doc "The layer of `module`, or nil when it is unclassified."
  @spec classify(String.t()) :: layer() | nil
  def classify(module) do
    cond do
      composition?(module) -> :composition
      web?(module) -> :web
      contribution?(module) -> :library
      true -> prefix_layer(module)
    end
  end

  @doc "The contribution package's modules (`Cadence.Contribution.*`, D1) are a library."
  @spec contribution?(String.t()) :: boolean()
  def contribution?(module),
    do: module == "Cadence.Contribution" or String.starts_with?(module, "Cadence.Contribution.")

  @doc "The area namespaces (everything but `Platform`)."
  @spec area_namespaces() :: [String.t()]
  def area_namespaces, do: @area_namespaces

  @doc "Whether `namespace` (the segment after `Cadence`) names an area app's namespace."
  @spec area_namespace?(String.t()) :: boolean()
  def area_namespace?(namespace), do: namespace in @area_namespaces

  @doc "The fixed composition list: the only modules outside the layers."
  @spec composition?(String.t()) :: boolean()
  def composition?(module) do
    module in [
      "Cadence",
      "Cadence.Application",
      "Cadence.ExtensionCatalog",
      "Cadence.RootComposition",
      "CadenceWeb"
    ] or
      String.starts_with?(module, "Cadence.Smoke.") or String.starts_with?(module, "Mix.Tasks.")
  end

  @spec web?(String.t()) :: boolean()
  def web?(module), do: module == "CadenceWeb" or String.starts_with?(module, "CadenceWeb.")

  @doc "The layer named by the `Cadence.<Layer>.` prefix, or nil."
  @spec prefix_layer(String.t()) :: layer() | nil
  def prefix_layer(module), do: module |> split() |> elem(0)

  @doc "The feature segment of a layer-prefixed module, or nil."
  @spec prefix_feature(String.t()) :: String.t() | nil
  def prefix_feature(module), do: module |> split() |> elem(1)

  @doc "`Layer.Feature` of a namespaced module, the key the SQL table owners use."
  @spec feature_key(String.t()) :: String.t() | nil
  def feature_key(module) do
    case String.split(module, ".") do
      ["Cadence", layer, feature | _] -> if known?(layer), do: layer <> "." <> feature
      _ -> nil
    end
  end

  @spec allowed?(layer(), layer()) :: boolean()
  def allowed?(from, to), do: to in Map.get(@allowed, from, [])

  @spec plane?(layer() | nil) :: boolean()
  def plane?(layer), do: layer in @planes

  @doc """
  The layers whose features have a public surface (ADR-025 section 4): the three planes and
  Platform. Reads is not a sink of the surface rule: its modules are the screen queries the
  console calls (DEC-ORCH-17.2).
  """
  @spec surface_sink?(layer() | nil) :: boolean()
  def surface_sink?(layer), do: layer in @surface_sinks

  @doc "ADR-025 section 4: a feature's top module, or anything under its `Contracts`."
  @spec public_surface?(String.t()) :: boolean()
  def public_surface?(module) do
    case String.split(module, ".") do
      ["Cadence", layer, _feature] -> known?(layer)
      ["Cadence", layer, _feature, "Contracts" | _] -> known?(layer)
      _ -> false
    end
  end

  @doc "A runtime plug-in: a module with a `Runtime` segment under its feature (`Cadence.<Area>.<Feature>.Runtime...`)."
  @spec plug_in?(String.t()) :: boolean()
  def plug_in?(module) do
    case String.split(module, ".") do
      ["Cadence", layer, _feature, "Runtime" | _] -> known?(layer)
      _ -> false
    end
  end

  @doc "A module under a feature's `Contracts` namespace (`Cadence.<Layer>.<Feature>.Contracts...`)."
  @spec contracts?(String.t()) :: boolean()
  def contracts?(module) do
    case String.split(module, ".") do
      ["Cadence", layer, _feature, "Contracts" | _] -> known?(layer)
      _ -> false
    end
  end

  @doc """
  What a `Contracts` module may reference: libraries, other Contracts modules and Platform top
  modules (DEC-ORCH-20). Modules without a layer are other findings' business.
  """
  @spec contracts_dependency?(String.t(), layer() | nil) :: boolean()
  def contracts_dependency?(_module, nil), do: true
  def contracts_dependency?(_module, :library), do: true
  def contracts_dependency?(module, :platform), do: public_surface?(module)
  def contracts_dependency?(module, _layer), do: contracts?(module)

  defp split(module) do
    case String.split(module, ".") do
      ["Cadence", layer] ->
        {layer_of(layer), nil}

      ["Cadence", layer, feature | _] ->
        {layer_of(layer), feature}

      _ ->
        {nil, nil}
    end
  end

  defp known?(namespace), do: layer_of(namespace) != nil

  defp layer_of(namespace) do
    cond do
      is_map_key(@prefixes, namespace) -> Map.fetch!(@prefixes, namespace)
      namespace in @area_namespaces -> :area
      true -> nil
    end
  end
end
