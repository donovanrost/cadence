defmodule Cadence.Management.Spacecraft.ConfigKinds.SpacecraftOverride do
  @moduledoc """
  Change-set kind for a spacecraft's overrides of its profile (P3).

  Entity: the spacecraft. Document: `%{key => %{"value" => term, "reason" => text}}`, where the
  key is the overridden path with `.` written as `/` (`"frame_parameters/frame_size"`,
  `"routing/ttc/excluded_stations"`), so each override is one document key. An update changes
  keys: a map sets the override, `nil` resets it to the profile value. Route effects are
  derived after apply by the routes kind.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Management.Spacecraft.ConfigKinds.SpacecraftProfile
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Management.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Effective
  alias Cadence.Management.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.Platform.ConfigFields, as: F

  @impl true
  def kind, do: "spacecraft_override"

  @impl true
  def id_prefix, do: "spacecraft"

  @doc "The document key for an override path."
  @spec key(String.t()) :: String.t()
  def key(path), do: String.replace(path, ".", "/")

  @doc "The override path for a document key."
  @spec path(String.t()) :: String.t()
  def path(key), do: String.replace(key, "/", ".")

  @impl true
  def load(organization_id, mission_id, ids) do
    {:ok, existing} =
      SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, ids)

    overrides = Overrides.list(organization_id, mission_id, Map.keys(existing))

    Map.new(existing, fn {id, _spacecraft} ->
      {id,
       overrides
       |> Map.get(id, %{})
       |> Map.new(fn {path, o} -> {key(path), %{"value" => o.value, "reason" => o.reason}} end)}
    end)
  end

  @impl true
  def normalize(:update, _id, %{} = document) do
    document = Map.reject(document, fn {_key, value} -> is_nil(value) end)

    errors =
      Enum.flat_map(document, fn {key, value} ->
        cond do
          not Overrides.overridable?(path(key)) ->
            [F.error(key, "#{path(key)} can't be overridden")]

          not (is_map(value) and Map.has_key?(value, "value")) ->
            [F.error(key, "Give the override a value")]

          # mms-security on #581: the pin is a composition id, never its display number.
          path(key) == "composition_id" and not is_binary(value["value"]) ->
            [F.error(key, "Choose a mission composition")]

          true ->
            F.text(value, "reason", 1..500, label: "Reason")
            |> Enum.map(&%{&1 | path: key <> ".reason"})
        end
      end)

    F.result(document, errors)
  end

  def normalize(_action, _id, _document),
    do: {:error, [F.error("", "Overrides are changed on an existing spacecraft")]}

  @impl true
  # DECISIONS #36/#65: a catalog override moves the spacecraft's catalog through a generation;
  # it must name a catalog revision that exists.
  def validate(organization_id, mission_id, _action, entity_id, previous, proposed)
      when is_map(proposed) do
    errors =
      Enum.flat_map(proposed, fn {key, value} ->
        with "catalog_revision_id" <- path(key),
             %{"value" => catalog} when is_binary(catalog) <- value,
             {:error, errors} <-
               SpacecraftProfile.catalog_exists(organization_id, mission_id, catalog, key) do
          errors
        else
          _ok -> []
        end
      end) ++
        apids_errors(organization_id, mission_id, entity_id, proposed) ++
        pins().errors(
          organization_id,
          mission_id,
          pin(previous),
          pin(proposed),
          "composition_id"
        )

    if errors == [], do: :ok, else: {:error, errors}
  end

  def validate(_organization_id, _mission_id, _action, _entity_id, _previous, _proposed), do: :ok

  @impl true
  # D3 (#544): the client overrides the composition; Cadence derives the catalog override from it,
  # with the composition override's reason.
  def translate(organization_id, mission_id, _previous, proposed, touched) do
    with {:ok, {catalog, composition}} <-
           pins().derive(
             organization_id,
             mission_id,
             value(proposed, "composition_id"),
             if("catalog_revision_id" in touched, do: value(proposed, "catalog_revision_id"))
           ) do
      reason = reason(proposed, "composition_id")

      {:ok,
       proposed
       |> put_pin("catalog_revision_id", catalog, reason)
       |> put_pin("composition_id", composition, reason)}
    end
  end

  defp put_pin(document, key, nil, _reason), do: Map.put(document, key, nil)

  defp put_pin(document, key, value, reason) do
    case Map.get(document, key) do
      %{"value" => ^value} -> document
      _other -> Map.put(document, key, %{"value" => value, "reason" => reason})
    end
  end

  defp reason(document, key) do
    case Map.get(document || %{}, key) do
      %{"reason" => reason} when is_binary(reason) -> reason
      _none -> nil
    end
  end

  defp pin(document) do
    {value(document, "catalog_revision_id"), value(document, "composition_id")}
  end

  defp value(document, key) do
    case Map.get(document || %{}, key) do
      %{"value" => value} -> value
      _none -> nil
    end
  end

  @impl true
  def write(organization_id, mission_id, :update, id, previous, proposed, _options) do
    previous = previous || %{}
    # A reset arrives as a key patched to nil.
    proposed = Map.reject(proposed, fn {_key, value} -> is_nil(value) end)

    for {key, _} <- previous, not Map.has_key?(proposed, key) do
      Overrides.delete(organization_id, mission_id, id, path(key))
    end

    Enum.reduce_while(proposed, {:ok, proposed, []}, fn {key, override}, acc ->
      if Map.get(previous, key) == override,
        do: {:cont, acc},
        else: put_override(organization_id, mission_id, id, key, override, acc)
    end)
  end

  defp put_override(organization_id, mission_id, id, key, override, acc) do
    attrs = %{reason: override["reason"]}

    case Overrides.put(organization_id, mission_id, id, path(key), override["value"], attrs) do
      {:ok, _} -> {:cont, acc}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  @impl true
  def summary(_action, previous, proposed) do
    previous = previous || %{}
    added = Map.keys(proposed || %{}) -- Map.keys(previous)
    removed = Map.keys(previous) -- Map.keys(proposed || %{})

    case {added, removed} do
      {[], [key | _]} -> "Reset #{path(key)} to the profile"
      {[key | _], _} -> "Override #{path(key)}"
      _ -> "Change overrides"
    end
  end

  @impl true
  def runtime_impact(_action, _previous, _proposed), do: :none

  # L22: an override's handled APIDs must be ones the spacecraft's catalog defines: its own
  # catalog override in the same op, else the catalog its profile (with overrides) sets.
  defp apids_errors(organization_id, mission_id, spacecraft_id, proposed) do
    case proposed["handled_apids"] do
      %{"value" => apids} ->
        path = "handled_apids.value"

        with [] <- SpacecraftProfile.apids_shape(apids, path),
             catalog = override_catalog(organization_id, mission_id, spacecraft_id, proposed),
             :ok <-
               SpacecraftProfile.apids_in_catalog(
                 organization_id,
                 mission_id,
                 catalog,
                 apids,
                 path
               ) do
          []
        else
          {:error, errors} -> errors
          errors when is_list(errors) -> errors
        end

      _not_set ->
        []
    end
  end

  defp override_catalog(organization_id, mission_id, spacecraft_id, proposed) do
    with nil <- get_in(proposed, ["catalog_revision_id", "value"]),
         {:ok, sc} <- SpacecraftStore.fetch_spacecraft(organization_id, mission_id, spacecraft_id),
         true <- is_binary(sc.spacecraft_type_id),
         {:ok, profile} <-
           SpacecraftTypeStore.fetch_spacecraft_type_version(
             organization_id,
             mission_id,
             sc.spacecraft_type_id,
             sc.spacecraft_type_version
           ) do
      overrides =
        organization_id
        |> Overrides.list(mission_id, [spacecraft_id])
        |> Map.get(spacecraft_id, %{})

      Effective.resolve(profile, overrides)["catalog_revision_id"]
    else
      catalog when is_binary(catalog) -> catalog
      _no_profile -> nil
    end
  end

  # D3's pin rules (#544) live with the mission model (Cadence.Management.MissionModels.CompositionPin),
  # configured so this kind has no compile-time edge to the catalog context.
  defp pins, do: Application.fetch_env!(:cadence_management, :composition_pins)
end
