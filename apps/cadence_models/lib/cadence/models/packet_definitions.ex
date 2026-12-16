defmodule Cadence.Models.PacketDefinitions do
  @moduledoc """
  The governed packet definitions of a mission (the Models side of the plan's telemetry packets):
  immutable under `(mission, packet_definition_id, version)` (#534), their rows, and the one
  place that reads and writes them. `Governance` persists and loads binding sets through this
  module; the row schemas are private to it.

  `resolve_versions/4` resolves each plan packet definition's version by content (domain's note
  §2, amendment 1), before a binding set is built: each instance's capability config names the
  version, and the set's hash covers it, so the version must be right before the set exists.

  For each definition (the plan decodes them all as version 1):
  - a stored version of that `(mission, packet_definition_id)` with the same content
    (`Content`) is reused;
  - otherwise it gets the next version: one past every stored version and every version already
    given in this generation.

  The accumulator carries what this generation has resolved, `%{packet_definition_id =>
  [{version, content}]}`, so one generation over several catalogs (a canary on another revision)
  gives distinct new contents distinct versions, and the same content the same one. A caller with
  a single catalog starts from `%{}`. Read-only: two generations racing to the same next version are
  caught at persist, which refuses the second (it re-resolves on retry).
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Models.PacketDefinitions.{Content, DefinitionRow, FieldRow}
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.{FieldDefinition, PacketDefinition}

  @type acc :: %{binary() => [{pos_integer(), term()}]}

  @doc """
  The name of a packet definition at `version`, else of its newest version; nil when the mission
  has no such definition. The console names a sample's packet by it.
  """
  @spec packet_name(binary(), binary(), binary(), pos_integer() | nil) :: binary() | nil
  def packet_name(organization_id, mission_id, packet_definition_id, version) do
    from(d in DefinitionRow,
      where:
        d.organization_id == ^organization_id and d.mission_id == ^mission_id and
          d.packet_definition_id == ^packet_definition_id,
      order_by: [desc: d.version],
      select: {d.version, d.packet_name}
    )
    |> Repo.all()
    |> then(fn rows -> List.keyfind(rows, version, 0) || List.first(rows) end)
    |> case do
      {_version, name} -> name
      nil -> nil
    end
  end

  @spec resolve_versions(binary() | nil, binary(), [PacketDefinition.t()], acc()) ::
          {:ok, [PacketDefinition.t()], acc()}
  def resolve_versions(_organization_id, mission_id, definitions, acc)
      when is_binary(mission_id) and is_list(definitions) and is_map(acc) do
    stored = stored(mission_id, definitions |> Enum.map(& &1.packet_definition_id) |> Enum.uniq())

    {resolved, acc} =
      Enum.map_reduce(definitions, acc, fn %PacketDefinition{} = definition, acc ->
        id = definition.packet_definition_id
        content = Content.of(definition)
        known = Map.get(stored, id, []) ++ Map.get(acc, id, [])
        version = same(known, content) || next(known)

        {%PacketDefinition{definition | version: version},
         Map.update(acc, id, [{version, content}], &Enum.uniq([{version, content} | &1]))}
      end)

    # Observability, and the seam #534's race test uses (api-ops' condition 3).
    :telemetry.execute(
      [:cadence, :governance, :packet_definitions, :resolved],
      %{count: length(resolved)},
      %{
        mission_id: mission_id,
        versions: Enum.map(resolved, &{&1.packet_definition_id, &1.version})
      }
    )

    {:ok, resolved, acc}
  end

  defp same(known, content),
    do:
      Enum.find_value(known, fn {version, known_content} ->
        known_content == content && version
      end)

  defp next([]), do: 1
  defp next(known), do: known |> Enum.map(&elem(&1, 0)) |> Enum.max() |> Kernel.+(1)

  # Every stored version of these definitions, with its content: one query.
  defp stored(_mission_id, []), do: %{}

  defp stored(mission_id, ids) do
    DefinitionRow
    |> where([row], row.mission_id == ^mission_id and row.packet_definition_id in ^ids)
    |> preload(:field_rows)
    |> Repo.all()
    |> Enum.group_by(& &1.packet_definition_id, &{&1.version, Content.of(&1)})
  end

  def persist_all(repo, packet_definitions) do
    Enum.reduce_while(packet_definitions, {:ok, %{}}, fn %PacketDefinition{} = packet_definition,
                                                         {:ok, acc} ->
      case persist(repo, packet_definition) do
        {:ok, %DefinitionRow{} = row} ->
          {:cont, {:ok, Map.put(acc, packet_definition_key(packet_definition), row)}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  @doc """
  Writes a packet definition under `(mission, packet_definition_id, version)`, which it never
  changes afterwards (#534): a new key is written whole; the same key with the same content
  (`Content`) is a no-op apart from DECISIONS #73's identity fill; the same key
  with another content is `{:error, {:packet_definition_content_changed, id, version}}`, and the
  caller's transaction writes nothing. Fields are never added to an existing version (they used to
  be merged in, so an earlier binding set re-read to fields it never had). The version is the
  caller's, resolved by content before the binding set was built
  (`resolve_versions/4`); a refusal here is a race with another
  generation that resolved the same next version, and a retry re-resolves.
  """
  def persist(repo, %PacketDefinition{} = packet_definition) do
    changeset = DefinitionRow.changeset(packet_definition)

    case repo.insert(changeset,
           on_conflict: :nothing,
           conflict_target: [:mission_id, :packet_definition_id, :version]
         ) do
      {:ok, %DefinitionRow{id: id} = row} when is_integer(id) ->
        with {:ok, _fields} <- insert_fields(repo, row, packet_definition), do: {:ok, row}

      {:ok, _existing} ->
        repo
        |> stored_row(packet_definition)
        |> same_content(repo, packet_definition)

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  defp stored_row(repo, %PacketDefinition{} = packet_definition) do
    DefinitionRow
    |> repo.get_by!(
      mission_id: packet_definition.mission_id,
      packet_definition_id: packet_definition.packet_definition_id,
      version: packet_definition.version
    )
    |> repo.preload(:field_rows)
  end

  defp same_content(%DefinitionRow{} = row, repo, packet_definition) do
    if Content.of(row) == Content.of(packet_definition) do
      fill_field_identity(repo, row, packet_definition)
    else
      {:error,
       {:packet_definition_content_changed, packet_definition.packet_definition_id,
        packet_definition.version}}
    end
  end

  defp insert_fields(repo, %DefinitionRow{} = row, packet_definition) do
    Enum.reduce_while(packet_definition.fields, {:ok, []}, fn %FieldDefinition{} = field,
                                                              {:ok, acc} ->
      case repo.insert(FieldRow.changeset(row.id, field)) do
        {:ok, %FieldRow{} = field_row} -> {:cont, {:ok, [field_row | acc]}}
        {:error, %Changeset{} = changeset} -> {:halt, {:error, changeset}}
      end
    end)
  end

  # DECISIONS #73: a field row written before its identity was persisted gains it when the same
  # content is persisted again with it. NULL-only: a stored identity is never replaced, and no
  # other column moves (the field trigger allows exactly this, ca-security on #534).
  defp fill_field_identity(repo, %DefinitionRow{} = row, packet_definition) do
    incoming = Map.new(packet_definition.fields, &{&1.field_id, &1})

    row.field_rows
    |> Enum.flat_map(&identity_fill(&1, Map.get(incoming, &1.field_id)))
    |> Enum.each(fn {field_row, changes} ->
      field_row |> Changeset.change(changes) |> repo.update!()
    end)

    {:ok, row}
  end

  defp identity_fill(%FieldRow{} = field_row, %FieldDefinition{} = field) do
    changes =
      for {column, value} <- [
            parameter_id: field.parameter_id,
            qualified_name: field.qualified_name
          ],
          is_nil(Map.fetch!(field_row, column)) and is_binary(value),
          into: %{},
          do: {column, value}

    if changes == %{}, do: [], else: [{field_row, changes}]
  end

  defp identity_fill(_field_row, _field), do: []

  @doc """
  The packet definitions at `refs` (`{mission_id, packet_definition_id, version}`) in one query,
  fields ordered by offset, as `%{ref => PacketDefinition}`.
  """
  @spec fetch_all([{binary(), binary(), pos_integer()}]) ::
          {:ok, %{tuple() => PacketDefinition.t()}}
  def fetch_all([]), do: {:ok, %{}}

  def fetch_all(refs) when is_list(refs) do
    filter =
      Enum.reduce(refs, dynamic(false), fn {mission_id, packet_definition_id, version},
                                           dynamic_filter ->
        dynamic(
          [packet_definition_row],
          ^dynamic_filter or
            (packet_definition_row.mission_id == ^mission_id and
               packet_definition_row.packet_definition_id == ^packet_definition_id and
               packet_definition_row.version == ^version)
        )
      end)

    rows =
      DefinitionRow
      |> where(^filter)
      |> preload(field_rows: ^field_preload_query())
      |> Repo.all()

    {:ok,
     Map.new(rows, fn %DefinitionRow{} = row ->
       packet_definition = to_packet_definition(row)
       {packet_definition_key(packet_definition), packet_definition}
     end)}
  end

  @doc "One packet definition by `{mission_id, packet_definition_id, version}`."
  @spec fetch({binary(), binary(), pos_integer()}) ::
          {:ok, PacketDefinition.t()} | {:error, {:packet_definition_not_found, tuple()}}
  def fetch({mission_id, packet_definition_id, version} = ref) do
    packet_definition_row =
      DefinitionRow
      |> where(
        [packet_definition_row],
        packet_definition_row.mission_id == ^mission_id and
          packet_definition_row.packet_definition_id == ^packet_definition_id and
          packet_definition_row.version == ^version
      )
      |> preload(field_rows: ^field_preload_query())
      |> Repo.one()

    case packet_definition_row do
      %DefinitionRow{} = row -> {:ok, to_packet_definition(row)}
      nil -> {:error, {:packet_definition_not_found, ref}}
    end
  end

  defp field_preload_query,
    do:
      from(field_row in FieldRow, order_by: [asc: field_row.offset_bits, asc: field_row.field_id])

  defp to_packet_definition(%DefinitionRow{} = packet_definition_row) do
    fields =
      Enum.map(packet_definition_row.field_rows, fn %FieldRow{} = field_row ->
        %FieldDefinition{
          field_id: field_row.field_id,
          name: field_row.name,
          offset_bits: field_row.offset_bits,
          size_bits: field_row.size_bits,
          data_type: telemetry_data_type(field_row.data_type),
          byte_order: telemetry_byte_order(field_row.byte_order),
          engineering_unit: field_row.engineering_unit,
          parameter_id: field_row.parameter_id,
          qualified_name: field_row.qualified_name
        }
      end)

    %PacketDefinition{
      packet_definition_id: packet_definition_row.packet_definition_id,
      organization_id: packet_definition_row.organization_id,
      mission_id: packet_definition_row.mission_id,
      packet_name: packet_definition_row.packet_name,
      apid: packet_definition_row.apid,
      version: packet_definition_row.version,
      fields: fields
    }
  end

  defp telemetry_data_type("uint"), do: :uint
  defp telemetry_data_type("int"), do: :int
  defp telemetry_data_type("bool"), do: :bool
  defp telemetry_data_type("float"), do: :float
  defp telemetry_data_type("binary"), do: :binary

  defp telemetry_byte_order("big_endian"), do: :big_endian
  defp telemetry_byte_order("little_endian"), do: :little_endian

  defp packet_definition_key(%PacketDefinition{} = packet_definition) do
    {packet_definition.mission_id, packet_definition.packet_definition_id,
     packet_definition.version}
  end
end
