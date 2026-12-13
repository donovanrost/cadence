defmodule Cadence.Reads.ConfigLabels do
  @moduledoc """
  Display fields for change-set previews and revision entries (fe-setup / ux): each item gets
  `entity_name`, an item that names a fleet gets `spacecraft_count` and `spacecraft_sample` (the
  first 5 craft by name) in place of its id list, and each changed path gets the kind schema's `label` and `unit`, so the console
  can say "Earendil Block 1 · TM frame length is 1,024 bytes now, not 900 bytes as r8 left it".
  Names come from the documents (`display_name`), else the entity's current document; a
  spacecraft-keyed kind (overrides, routes) takes the spacecraft's name. Unknown ones stay nil.

  Labels come from the kind's edit schema (`ConfigKindSchema`); kinds without one fall back to the
  labels their editors already use: a profile's fields from `Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Schema`
  (`frame_parameters.frame_size` is "TM frame length", bytes), an override's from the profile
  field it overrides, and a spacecraft's from a small map. A label may carry `format`
  (`"version"`: show 4 as "v4").
  """

  alias Cadence.Management.Comms.Contracts.ListenerChoice
  alias Cadence.Management.Configuration.Kinds
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Schema
  alias Cadence.Reads.ConfigKindSchema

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

    %{
      preview
      | checks:
          Enum.map(preview.checks, fn check ->
            %{
              check
              | items:
                  Enum.map(check.items, fn item ->
                    item
                    |> decorate(names, fields, relay_names)
                    |> spacecraft_sample(organization_id, mission_id)
                  end)
            }
          end),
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
  # more", not a 1,200-name read (#796).
  defp spacecraft_sample(%{spacecraft_ids: ids} = item, organization_id, mission_id)
       when is_list(ids) do
    item
    |> Map.delete(:spacecraft_ids)
    |> Map.put(:spacecraft_count, length(ids))
    |> Map.put(
      :spacecraft_sample,
      organization_id
      |> SpacecraftStore.name_sample(mission_id, ids, @sample)
      |> Enum.map(&sample_entry/1)
    )
  end

  defp spacecraft_sample(item, _organization_id, _mission_id), do: item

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
    labels = Map.get(fields, kind, %{})

    item
    |> Map.put(:entity_name, Map.get(names, {kind, id}))
    |> label_list(:paths, labels, relay_names)
    |> label_list(:fields, labels, relay_names)
  end

  defp decorate(item, _names, _fields, _relay_names), do: item

  defp label_list(item, key, labels, relay_names) do
    case Map.get(item, key) do
      list when is_list(list) ->
        labeled = Enum.map(list, &label(&1, labels))
        labeled = labeled |> listener_labels(item) |> relay_labels(item, relay_names)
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

    case SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, ids) do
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

  defp label(%{path: path} = entry, labels) do
    field = Map.get(labels, path, %{})

    entry
    |> Map.merge(%{label: field[:label], unit: field[:unit]})
    |> then(&if(field[:format], do: Map.put(&1, :format, field.format), else: &1))
  end

  defp label(entry, _labels), do: entry

  defp listener_labels(fields, %{kind: "transport"} = item) do
    action = Map.get(item, :action, Map.get(item, :op))

    reset? =
      Enum.any?(fields, fn
        %{path: "configuration.mode", after: mode} ->
          mode in ["connect", :connect]

        %{path: "configuration.direction_capability", after: direction} ->
          direction in ["outbound", "bidirectional", :outbound, :bidirectional]

        _other ->
          false
      end)

    path = ListenerChoice.path()

    Enum.map(fields, fn
      %{path: ^path, before: before, after: later} = entry ->
        entry
        |> Map.put(:before_label, listener_word(before, action in ["create", :create]))
        |> Map.put(:after_label, listener_word(later, action in ["delete", :delete]))
        |> listener_reset_note(reset?)

      entry ->
        entry
    end)
  end

  defp listener_labels(fields, _item), do: fields

  defp listener_reset_note(%{before: "shared", after: value} = field, true)
       when value in [nil, "own"],
       do: Map.put(field, :note, ListenerChoice.reset_reason())

  defp listener_reset_note(field, _reset?), do: field

  defp listener_word(nil, true), do: nil

  defp listener_word(value, _absent?) do
    Enum.find_value(ListenerChoice.options(), fn {label, option} ->
      if option == (value || "own"), do: label
    end)
  end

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
    loaded =
      case Kinds.fetch(kind) do
        {:ok, module} -> module.load(organization_id, mission_id, ids)
        _unknown -> %{}
      end

    for item <- items,
        lookup_kind(item.kind) == kind,
        name = name_of(Map.get(loaded, item.entity_id)),
        into: %{},
        do: {{item.kind, item.entity_id}, name}
  end

  defp schemas(organization_id, mission_id, items) do
    items
    |> Enum.map(&Map.get(&1, :kind))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Map.new(fn kind ->
      # The edit schema wins where it has the path; the fallback keeps paths it doesn't edit
      # (a spacecraft's metadata.norad_id) and display hints such as `format`.
      case ConfigKindSchema.fields(kind, organization_id, mission_id) do
        {:ok, fields} ->
          schema = Map.new(fields, &{&1.path, &1})

          {kind,
           Map.merge(fallback(kind), schema, fn _path, hint, field -> Map.merge(hint, field) end)}

        _none ->
          {kind, fallback(kind)}
      end
    end)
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
