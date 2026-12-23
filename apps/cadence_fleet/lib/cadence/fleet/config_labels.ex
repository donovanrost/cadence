defmodule Cadence.Fleet.ConfigLabels do
  @moduledoc """
  Display fields for change-set previews and revision entries (fe-setup / ux): each item gets
  `entity_name`, an item that names a fleet gets `spacecraft_count` and `spacecraft_sample` (the
  first 5 craft by name) in place of its id list, and each changed path gets the kind schema's `label` and `unit`, so the console
  can say "Earendil Block 1 · TM frame length is 1,024 bytes now, not 900 bytes as r8 left it".
  Names come from the documents (`display_name`), else the entity's current document; a
  spacecraft-keyed kind (overrides, routes) takes the spacecraft's name. Unknown ones stay nil.

  Labels come from the kind's edit schema (`ConfigKindSchema`); kinds without one fall back to the
  labels their editors already use: a profile's fields from `Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema`
  (`frame_parameters.frame_size` is "TM frame length", bytes), an override's from the profile
  field it overrides, and a spacecraft's from a small map. A label may carry `format`
  (`"version"`: show 4 as "v4").
  """

  alias Cadence.Fleet.ChangeSets
  alias Cadence.Fleet.ConfigKindSchema
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema

  @spacecraft_keyed ~w(spacecraft_override spacecraft_routes)
  @relay_origins "relay.origin_spacecraft_ids"

  @doc "Adds display fields to a preview's conflict items and diffs."
  @spec preview(binary(), binary(), map() | nil) :: map() | nil
  def preview(_organization_id, _mission_id, nil), do: nil

  def preview(organization_id, mission_id, preview) do
    items = Enum.flat_map(preview.checks, & &1.items) ++ preview.diffs
    names = names(organization_id, mission_id, items, %{})
    fields = schemas(organization_id, mission_id, items)
    relay_names = relay_names(organization_id, mission_id, items)
    transport_effects = Map.new(Map.get(preview, :effects, []), &{&1.op_id, &1})

    samples =
      spacecraft_samples(organization_id, mission_id, Enum.flat_map(preview.checks, & &1.items))

    {checks, _next} =
      Enum.map_reduce(preview.checks, 0, fn check, index ->
        items =
          check.items
          |> Enum.with_index(index)
          |> Enum.map(fn {item, at} ->
            item |> decorate(names, fields, relay_names) |> spacecraft_sample(at, samples)
          end)

        {%{check | items: items}, index + length(items)}
      end)

    %{
      preview
      | checks: checks,
        diffs:
          Enum.map(preview.diffs, fn diff ->
            diff
            |> decorate(names, fields, relay_names)
            |> transport_route_note(Map.get(transport_effects, Map.get(diff, :op_id)))
          end)
    }
  end

  defp transport_route_note(%{kind: "transport", fields: [first | rest]} = diff, %{
         route_count: count,
         transport_version: version
       }) do
    note = "Routes on this transport: #{count} move to version #{version}."
    first = Map.update(first, :note, note, &"#{&1} #{note}")
    %{diff | fields: [first | rest]}
  end

  defp transport_route_note(diff, _effect), do: diff

  @sample 5

  # An item that moves or names a fleet carries `spacecraft_count` and the first few craft by name
  # (`spacecraft_sample`), never the whole id list: the screen says "EARENDIL-001 and 1,199
  # more", not a 1,200-name read (#796). One statement names the samples of every item.
  defp spacecraft_samples(organization_id, mission_id, items) do
    ids_by_key =
      for {%{spacecraft_ids: ids}, index} <- Enum.with_index(items), is_list(ids), into: %{} do
        {index, ids}
      end

    Spacecraft.name_samples(organization_id, mission_id, ids_by_key, @sample)
  end

  defp spacecraft_sample(%{spacecraft_ids: ids} = item, index, samples) when is_list(ids) do
    item
    |> Map.delete(:spacecraft_ids)
    |> Map.put(:spacecraft_count, length(ids))
    |> Map.put(:spacecraft_sample, samples |> Map.get(index, []) |> Enum.map(&sample_entry/1))
  end

  defp spacecraft_sample(item, _index, _samples), do: item

  defp sample_entry(%{"id" => id, "name" => name}), do: %{id: id, name: name}

  @doc "Adds display fields to a revision's entries (or a compare's, which carry no documents)."
  @spec revision(binary(), binary(), map()) :: map()
  def revision(organization_id, mission_id, %{entries: entries} = revision) do
    documented =
      entries
      |> Map.new(fn entry ->
        {{entry.kind, entry.entity_id},
         name_of(Map.get(entry, :after)) || name_of(Map.get(entry, :before))}
      end)

    names = names(organization_id, mission_id, entries, documented)
    fields = schemas(organization_id, mission_id, entries)
    relay_names = relay_names(organization_id, mission_id, entries)
    %{revision | entries: Enum.map(entries, &decorate(&1, names, fields, relay_names))}
  end

  def revision(_organization_id, _mission_id, revision), do: revision

  defp decorate(%{kind: kind, entity_id: id} = item, names, fields, relay_names) do
    %{labels: labels, module: module} = Map.get(fields, kind, %{labels: %{}, module: nil})

    item
    |> Map.put(:entity_name, Map.get(names, {kind, id}))
    |> label_list(:paths, {labels, module}, relay_names)
    |> label_list(:fields, {labels, module}, relay_names)
  end

  defp decorate(item, _names, _fields, _relay_names), do: item

  defp label_list(item, key, {labels, module}, relay_names) do
    case Map.get(item, key) do
      list when is_list(list) ->
        labeled = Enum.map(list, &label(&1, labels))
        labeled = labeled |> kind_labels(module, item) |> relay_labels(item, relay_names)
        Map.put(item, key, labeled)

      _none ->
        item
    end
  end

  defp relay_names(organization_id, mission_id, items) do
    ids =
      for %{kind: "source_endpoint"} = item <- items,
          field <- Map.get(item, :fields, []) ++ Map.get(item, :paths, []),
          %{path: @relay_origins, before: before, after: after_value} <- [field],
          id <- (before || []) ++ (after_value || []),
          do: id

    case Spacecraft.fetch_spacecrafts_in_batches(organization_id, mission_id, ids) do
      {:ok, spacecraft} ->
        Map.new(spacecraft, fn {id, craft} ->
          {id, with_scid(craft.display_name, craft.scid)}
        end)

      {:error, _invalid_ids} ->
        %{}
    end
  end

  defp with_scid(name, scid) when is_integer(scid), do: "#{name} (SCID #{scid})"
  defp with_scid(name, _scid), do: name

  defp relay_labels(fields, %{kind: "source_endpoint"}, names) do
    Enum.map(fields, fn
      %{path: @relay_origins, before: before, after: after_value} = field ->
        Map.merge(field, %{
          before_label: describe_origins(before, names),
          after_label: describe_origins(after_value, names)
        })

      field ->
        field
    end)
  end

  defp relay_labels(fields, _item, _names), do: fields

  defp describe_origins(ids, _names) when ids in [nil, []], do: "No relay origins"

  defp describe_origins(ids, names) do
    Enum.map_join(ids, ", ", &Map.get(names, &1, "Unavailable spacecraft"))
  end

  # The kind words its own changes (a transport's listener choice): `ConfigKind.label/2`.
  defp kind_labels(fields, module, item) when is_atom(module) and not is_nil(module),
    do: if(function_exported?(module, :label, 2), do: module.label(item, fields), else: fields)

  defp kind_labels(fields, _module, _item), do: fields

  defp label(%{path: path} = entry, labels) do
    field = Map.get(labels, path, %{})

    entry
    |> Map.merge(%{label: field[:label], unit: field[:unit]})
    |> then(&if(field[:format], do: Map.put(&1, :format, field.format), else: &1))
  end

  defp label(entry, _labels), do: entry

  defp names(organization_id, mission_id, items, known) do
    items
    |> Enum.filter(&(is_map_key(&1, :kind) and is_map_key(&1, :entity_id)))
    |> Enum.reject(&Map.get(known, {&1.kind, &1.entity_id}))
    |> Enum.group_by(&lookup_kind(&1.kind), & &1.entity_id)
    |> Enum.reduce(known, fn {kind, ids}, acc ->
      Map.merge(acc, load_names(organization_id, mission_id, kind, Enum.uniq(ids), items))
    end)
  end

  # Overrides and routes are keyed by the spacecraft: name them after it.
  defp lookup_kind(kind) when kind in @spacecraft_keyed, do: "spacecraft"
  defp lookup_kind(kind), do: kind

  defp load_names(organization_id, mission_id, kind, ids, items) do
    names =
      case ChangeSets.fetch_kind(kind) do
        {:ok, module} -> kind_names(module, organization_id, mission_id, ids)
        _unknown -> %{}
      end

    for item <- items,
        lookup_kind(item.kind) == kind,
        name = Map.get(names, item.entity_id),
        into: %{},
        do: {{item.kind, item.entity_id}, name}
  end

  # A kind that can name its entities without loading them does (`ConfigKind.names/3`).
  defp kind_names(module, organization_id, mission_id, ids) do
    if function_exported?(module, :names, 3) do
      module.names(organization_id, mission_id, ids)
    else
      organization_id
      |> module.load(mission_id, ids)
      |> Enum.flat_map(&document_name/1)
      |> Map.new()
    end
  end

  defp document_name({id, document}) do
    case name_of(document) do
      nil -> []
      name -> [{id, name}]
    end
  end

  defp schemas(organization_id, mission_id, items) do
    items
    |> Enum.map(&Map.get(&1, :kind))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Map.new(fn kind ->
      module = kind_module(kind)

      # The edit schema wins where it has the path; the fallback keeps paths it doesn't edit
      # (a spacecraft's metadata.norad_id) and display hints such as `format`.
      labels = kind |> fallback() |> with_schema(kind, organization_id, mission_id)
      {kind, %{labels: labels, module: module}}
    end)
  end

  defp with_schema(fallback, kind, organization_id, mission_id) do
    case ConfigKindSchema.fields(kind, organization_id, mission_id) do
      {:ok, fields} ->
        schema = Map.new(fields, &{&1.path, &1})
        Map.merge(fallback, schema, fn _path, hint, field -> Map.merge(hint, field) end)

      _none ->
        fallback
    end
  end

  defp kind_module(kind) do
    case ChangeSets.fetch_kind(kind) do
      {:ok, module} -> module
      _unknown -> nil
    end
  end

  @spacecraft [
    %{path: "display_name", label: "Name"},
    %{path: "scid", label: "SCID"},
    %{path: "metadata.norad_id", label: "NORAD ID"},
    %{path: "spacecraft_type_id", label: "Profile"},
    %{path: "spacecraft_type_version", label: "Profile version", format: "version"}
  ]

  defp fallback("spacecraft"), do: Map.new(@spacecraft, &{&1.path, &1})

  defp fallback("spacecraft_profile"),
    do: Map.new([%{path: "display_name", label: "Name"} | profile_fields()], &{&1.path, &1})

  # Override documents are `%{"frame_parameters/frame_size" => %{"value", "reason"}}`.
  defp fallback("spacecraft_override") do
    profile_fields()
    |> Enum.flat_map(fn field ->
      key = String.replace(field.path, ".", "/")

      [
        {key <> ".value", field},
        {key <> ".reason", %{label: field.label <> " override reason"}}
      ]
    end)
    |> Map.new()
  end

  defp fallback(_kind), do: %{}

  defp profile_fields, do: Enum.flat_map(Schema.sections(), & &1.fields)

  # U82: a station reads 'Inuvik · INU' (its name alone without a code); only station documents
  # carry a code.
  defp name_of(%{"display_name" => name, "code" => code})
       when is_binary(name) and is_binary(code) and code != "",
       do: "#{name} · #{code}"

  defp name_of(%{"display_name" => name}) when is_binary(name), do: name
  defp name_of(_document), do: nil
end
