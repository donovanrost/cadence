defmodule Cadence.Fleet.Spacecraft.ConfigKinds.SpacecraftOverride do
  @moduledoc """
  Change-set kind for a spacecraft's overrides of its profile (P3).

  Entity: the spacecraft. Document: `%{key => %{"value" => term, "reason" => text}}`, where the
  key is the overridden path with `.` written as `/` (`"frame_parameters/frame_size"`,
  `"routing/ttc/excluded_stations"`), so each override is one document key. An update changes
  keys: a map sets the override, `nil` resets it to the profile value. Route effects are
  derived after apply by the routes kind.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Fleet.Spacecraft.ConfigKinds.SpacecraftProfile
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Effective
  alias Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.Models.MissionModels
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
  def load(organization_id, mission_id, ids),
    do: organization_id |> load_with_spacecraft(mission_id, ids) |> elem(0)

  # The documents, and the spacecraft they are of (a batch's checks need them too).
  defp load_with_spacecraft(organization_id, mission_id, ids) do
    {:ok, existing} =
      SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, ids)

    overrides = Overrides.list(organization_id, mission_id, Map.keys(existing))

    documents =
      Map.new(existing, fn {id, _spacecraft} ->
        {id,
         overrides
         |> Map.get(id, %{})
         |> Map.new(fn {path, o} -> {key(path), %{"value" => o.value, "reason" => o.reason}} end)}
      end)

    {documents, existing}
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
      when is_map(proposed),
      do: check(organization_id, mission_id, entity_id, previous, proposed, nil)

  def validate(_organization_id, _mission_id, _action, _entity_id, _previous, _proposed), do: :ok

  # The checks of `validate/6`. `existing` is a batch's spacecraft by id, so an op that sets
  # handled_apids need not read its craft and overrides again (nil: read them).
  defp check(organization_id, mission_id, entity_id, previous, proposed, existing) do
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
        apids_errors(organization_id, mission_id, {entity_id, previous, existing}, proposed) ++
        MissionModels.composition_pin_errors(
          organization_id,
          mission_id,
          pin(previous),
          pin(proposed),
          "composition_id"
        )

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  # D3 (#544): the client overrides the composition; Cadence derives the catalog override from it,
  # with the composition override's reason.
  def translate(organization_id, mission_id, _previous, proposed, touched) do
    with {:ok, {catalog, composition}} <-
           MissionModels.derive_composition_pin(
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

  # The consecutive overrides of distinct spacecraft are checked and written together: the
  # spacecraft and their overrides are read once, and the rows go in one statement to set and one
  # to reset, whatever the number of ops (QA-13001). An override is only ever an update.
  @impl true
  def batchable?(op), do: op.action == "update"

  @impl true
  def load_batch(organization_id, mission_id, ids) do
    {documents, existing} = load_with_spacecraft(organization_id, mission_id, ids)
    {documents, existing}
  end

  @impl true
  def write_batch(organization_id, mission_id, transitions, existing) do
    {outcomes, resets, puts} = plan_batch(organization_id, mission_id, transitions, existing)

    # `plan_batch/3` kept only paths that may be overridden, so neither refuses.
    :ok = Overrides.delete_many(organization_id, mission_id, resets)
    :ok = Overrides.put_many(organization_id, mission_id, puts)
    {:ok, outcomes}
  end

  # One outcome per transition, in order, and what to write for the ones that passed. A path that
  # may not be overridden refuses its op and ends the batch there: nothing after it runs.
  defp plan_batch(organization_id, mission_id, transitions, existing) do
    {outcomes, resets, puts, _halted} =
      Enum.reduce(transitions, {[], [], [], false}, fn
        _change, {outcomes, resets, puts, true} ->
          {outcomes, resets, puts, true}

        change, {outcomes, resets, puts, false} ->
          plan_change(organization_id, mission_id, change, existing, {outcomes, resets, puts})
      end)

    {Enum.reverse(outcomes), resets, puts}
  end

  defp plan_change(organization_id, mission_id, change, existing, {outcomes, resets, puts}) do
    case check(organization_id, mission_id, change.id, change.current, change.proposed, existing) do
      {:error, errors} -> {[{:invalid, errors} | outcomes], resets, puts, false}
      :ok -> plan_writes(change, {outcomes, resets, puts})
    end
  end

  defp plan_writes(change, {outcomes, resets, puts}) do
    previous = change.current || %{}
    proposed = Map.reject(change.proposed, fn {_key, value} -> is_nil(value) end)
    change_puts = override_puts(change.id, previous, proposed)

    if Enum.all?(change_puts, &Overrides.overridable?(&1.path)) do
      reset =
        for {key, _} <- previous, not Map.has_key?(proposed, key), do: {change.id, path(key)}

      {[{:ok, proposed} | outcomes], reset ++ resets, change_puts ++ puts, false}
    else
      {[{:error, :path_not_overridable} | outcomes], resets, puts, true}
    end
  end

  defp override_puts(id, previous, proposed) do
    for {key, override} <- proposed, Map.get(previous, key) != override do
      %{spacecraft_id: id, path: path(key), value: override["value"], reason: override["reason"]}
    end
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
  defp apids_errors(organization_id, mission_id, {spacecraft_id, previous, existing}, proposed) do
    case proposed["handled_apids"] do
      %{"value" => apids} ->
        path = "handled_apids.value"

        with [] <- SpacecraftProfile.apids_shape(apids, path),
             catalog =
               override_catalog(
                 organization_id,
                 mission_id,
                 {spacecraft_id, previous, existing},
                 proposed
               ),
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

  defp override_catalog(
         organization_id,
         mission_id,
         {spacecraft_id, previous, existing},
         proposed
       ) do
    with nil <- get_in(proposed, ["catalog_revision_id", "value"]),
         {:ok, sc} <- spacecraft(organization_id, mission_id, spacecraft_id, existing),
         true <- is_binary(sc.spacecraft_type_id),
         {:ok, profile} <-
           SpacecraftTypeStore.fetch_spacecraft_type_version(
             organization_id,
             mission_id,
             sc.spacecraft_type_id,
             sc.spacecraft_type_version
           ) do
      Effective.resolve(
        profile,
        stored_overrides(organization_id, mission_id, spacecraft_id, previous, existing)
      )["catalog_revision_id"]
    else
      catalog when is_binary(catalog) -> catalog
      _no_profile -> nil
    end
  end

  defp spacecraft(_organization_id, _mission_id, id, %{} = existing) do
    case Map.fetch(existing, id) do
      {:ok, spacecraft} -> {:ok, spacecraft}
      :error -> {:error, :not_found}
    end
  end

  defp spacecraft(organization_id, mission_id, id, nil),
    do: SpacecraftStore.fetch_spacecraft(organization_id, mission_id, id)

  # What is stored, as `Overrides.list/3` has it: a batch already holds it as the op's `previous`.
  defp stored_overrides(organization_id, mission_id, id, _previous, nil) do
    organization_id |> Overrides.list(mission_id, [id]) |> Map.get(id, %{})
  end

  defp stored_overrides(_organization_id, _mission_id, _id, previous, _existing) do
    Map.new(previous || %{}, fn {key, override} -> {path(key), %{value: override["value"]}} end)
  end
end
