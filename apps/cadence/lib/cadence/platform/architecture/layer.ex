defmodule Cadence.Platform.Architecture.Layer do
  @moduledoc """
  Classifies a module into an ADR-025 layer from its name, and holds the direction
  table and the public-surface test.

  A module's layer comes from, in order: the fixed composition list, the web
  namespace, a `planes/MAP.tsv` row (temporary, see `Cadence.Platform.Architecture.PlaneMap`),
  and the `Cadence.<Layer>.` prefix. The feature is the segment after the layer.
  """

  @prefixes %{
    "Management" => :management,
    "Control" => :control,
    "Data" => :data,
    "Platform" => :platform,
    "Reads" => :reads
  }

  @planes [:management, :control, :data]

  @allowed %{
    web: [:web, :reads, :management, :control, :data, :platform, :library],
    reads: [:reads, :management, :control, :data, :platform, :library],
    control: [:control, :management, :data, :platform, :library],
    management: [:management, :platform, :library],
    data: [:data, :platform, :library],
    platform: [:platform, :library],
    library: [:library]
  }

  @type layer ::
          :management
          | :control
          | :data
          | :platform
          | :reads
          | :library
          | :web
          | :composition

  @doc "The layer of `module`, or nil when it is unclassified."
  @spec classify(String.t(), %{optional(String.t()) => %{layer: layer()}}) :: layer() | nil
  def classify(module, plane_map) do
    cond do
      composition?(module) -> :composition
      web?(module) -> :web
      row = Map.get(plane_map, module) -> row.layer
      true -> prefix_layer(module)
    end
  end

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

  @doc """
  True when the module's name already carries its final layer: it has a layer prefix and no
  MAP row says a different layer (an unmoved file keeps its draft layer from the MAP).
  """
  @spec namespaced?(String.t(), map()) :: boolean()
  def namespaced?(module, plane_map) do
    case {prefix_layer(module), Map.get(plane_map, module)} do
      {nil, _} -> false
      {_layer, nil} -> true
      {layer, row} -> row.layer == layer
    end
  end

  @doc "`Layer.Feature` of a namespaced module, the key of `planes/sealed_features.txt`."
  @spec feature_key(String.t()) :: String.t() | nil
  def feature_key(module) do
    case String.split(module, ".") do
      ["Cadence", layer, feature | _] when is_map_key(@prefixes, layer) -> layer <> "." <> feature
      _ -> nil
    end
  end

  @spec allowed?(layer(), layer()) :: boolean()
  def allowed?(from, to), do: to in Map.get(@allowed, from, [])

  @spec plane?(layer() | nil) :: boolean()
  def plane?(layer), do: layer in @planes

  @doc "ADR-025 section 4: a feature's top module, or anything under its `Contracts`."
  @spec public_surface?(String.t()) :: boolean()
  def public_surface?(module) do
    case String.split(module, ".") do
      ["Cadence", layer, _feature] when is_map_key(@prefixes, layer) -> true
      ["Cadence", layer, _feature, "Contracts" | _] when is_map_key(@prefixes, layer) -> true
      _ -> false
    end
  end

  defp split(module) do
    case String.split(module, ".") do
      ["Cadence", layer] when is_map_key(@prefixes, layer) ->
        {Map.fetch!(@prefixes, layer), nil}

      ["Cadence", layer, feature | _] when is_map_key(@prefixes, layer) ->
        {Map.fetch!(@prefixes, layer), feature}

      _ ->
        {nil, nil}
    end
  end
end
