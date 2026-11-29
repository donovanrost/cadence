defmodule Cadence.Reads.CatalogCompositionPages do
  @moduledoc "The mission's paged catalog layers, compositions and proposed mount changes."

  import Ecto.Query

  alias Cadence.Catalog.ModelRevisions

  alias Cadence.MissionModels.{
    CompositionRekeys,
    CompositionRow,
    CompositionViews,
    EffectiveRevisionRow,
    LayerRow,
    RevisionLayerRow,
    RevisionRow
  }

  alias Cadence.Catalog.MissionModel.{Compiler, Mount}
  alias Cadence.Listing
  alias Cadence.Reads.CompositionActors
  alias Cadence.Repo

  @page_size 50
  @identity_page_size 100

  def layers(org, mission, params) do
    q = if is_binary(params["q"]), do: String.trim(params["q"]), else: ""
    basis = {:layers, org, mission, q}

    with {:ok, cursor} <- decode_cursor(params["cursor"], basis, :key) do
      base = layer_catalogs(org, mission, q)

      rows =
        base
        |> after_layer(cursor)
        |> order_by([layer], asc: layer.name, asc: layer.layer_id)
        |> limit(@page_size + 1)
        |> select([layer], %{
          layer_id: layer.layer_id,
          name: layer.name,
          content_sha256: layer.content_sha256,
          suggested_mount: fragment("? #>> '{value,suggested_mount}'", layer.source_document)
        })
        |> Repo.all()

      {rows, next} = take_page(rows, @page_size, basis, &[&1.name, &1.layer_id])
      sources = CompositionViews.catalog_sources(org, mission, Enum.map(rows, & &1.layer_id))

      {:ok,
       %{
         layers:
           Enum.map(rows, &Map.put(&1, :catalog_revision, catalog_revision(sources[&1.layer_id]))),
         total: Repo.aggregate(base, :count),
         next_cursor: next
       }}
    end
  end

  def compositions(org, mission, params) do
    basis = {:compositions, org, mission}

    with {:ok, cursor} <- decode_cursor(params["cursor"], basis, :time) do
      base = composition_scope(org, mission)

      rows =
        base
        |> before_composition(cursor)
        |> order_by([row], desc: row.inserted_at, desc: row.composition_id)
        |> limit(@page_size + 1)
        |> select([row], %{id: row.composition_id, at: row.inserted_at})
        |> Repo.all()

      {rows, next} = take_page(rows, @page_size, basis, &[DateTime.to_iso8601(&1.at), &1.id])

      {:ok,
       %{
         compositions: composition_views(org, mission, Enum.map(rows, & &1.id)),
         total: Repo.aggregate(base, :count),
         next_cursor: next
       }}
    end
  end

  def composition(org, mission, id) do
    case composition_views(org, mission, [id]) do
      [row] -> {:ok, row}
      [] -> {:error, :composition_not_found}
    end
  end

  def rekey(org, mission, %{"layer" => layer} = params) when is_binary(layer) do
    from = params["from"]
    to = params["to"]
    basis = {:rekey, org, mission, layer, from, to}

    with {:ok, cursor} <- decode_cursor(params["cursor"], basis, :index),
         :ok <- validate_mount("from", from),
         :ok <- validate_mount("to", to),
         layers = imported_layers(org, mission) |> where([row], row.layer_id == ^layer),
         true <- Repo.exists?(layers) do
      identity_page(layers, from, to, basis, cursor || 0)
    else
      false -> {:error, :layer_not_found}
      {:error, _} = error -> error
    end
  end

  def rekey(_org, _mission, _params), do: {:error, :layer_not_found}

  defp identity_page(layers, from, to, basis, index) do
    kinds = CompositionRekeys.kinds()

    declarations =
      from(layer in layers,
        join:
          item in fragment(
            "jsonb_array_elements(? #> '{value,declarations}')",
            layer.layer_document
          ),
        on: true,
        where: fragment("? ->> 'kind' = ANY(?)", item.value, type(^kinds, {:array, :string}))
      )

    total = if from == to, do: 0, else: Repo.aggregate(declarations, :count)

    rows =
      if index < total do
        from([_layer, item] in declarations,
          order_by: [
            asc: fragment("(? ->> 'qualified_name') COLLATE \"C\"", item.value),
            asc: fragment("(? ->> 'kind') COLLATE \"C\"", item.value),
            asc: fragment("(? ->> 'semantic_id') COLLATE \"C\"", item.value)
          ],
          offset: ^index,
          limit: @identity_page_size,
          select:
            {fragment("? ->> 'kind'", item.value), fragment("? ->> 'qualified_name'", item.value)}
        )
        |> Repo.all()
      else
        []
      end

    next_index = index + length(rows)
    next = if next_index < total, do: encode_cursor(next_index, basis)

    {:ok,
     %{
       identities:
         Enum.map(rows, fn {kind, name} -> CompositionRekeys.identity(kind, name, from, to) end),
       total: total,
       next_cursor: next
     }}
  end

  defp validate_mount(field, mount) do
    case Mount.validate_path(mount) do
      :ok -> :ok
      {:error, :invalid_path} -> {:error, {:mount_invalid, %{path: field}}}
      {:error, :too_deep} -> {:error, {:mount_too_deep, %{path: field, max: Mount.max_depth()}}}
    end
  end

  defp imported_layers(org, mission) do
    from(row in LayerRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          row.layer_kind == "imported"
    )
  end

  defp layer_catalogs(org, mission, q) do
    models = ModelRevisions.model_ids_query(org, mission)

    catalog =
      from(link in RevisionLayerRow,
        where:
          link.layer_id == parent_as(:layer).layer_id and
            link.revision_id in subquery(models),
        select: 1
      )

    query =
      from(layer in imported_layers(org, mission), as: :layer, where: exists(subquery(catalog)))

    if q == "" do
      query
    else
      pattern = "%" <> Listing.escape_like(q) <> "%"
      where(query, [layer], ilike(layer.name, ^pattern))
    end
  end

  defp composition_scope(org, mission) do
    from(row in CompositionRow, where: row.organization_id == ^org and row.mission_id == ^mission)
  end

  defp after_layer(query, nil), do: query

  defp after_layer(query, [name, id]),
    do: where(query, [layer], {layer.name, layer.layer_id} > {^name, ^id})

  defp before_composition(query, nil), do: query

  defp before_composition(query, {at, id}),
    do: where(query, [row], {row.inserted_at, row.composition_id} < {^at, ^id})

  defp composition_views(_org, _mission, []), do: []

  defp composition_views(org, mission, ids) do
    views = CompositionViews.for_ids(org, mission, ids)
    bases = bases(org, mission, ids)
    names = views |> Map.values() |> Enum.map(& &1.created_by)
    actors = CompositionActors.names(org, names)

    for id <- ids, {:ok, view} <- [Map.fetch(views, id)] do
      {revision, status} = Map.get(bases, id, {nil, "pending"})
      composition_view(view, {revision, status}, actors)
    end
  end

  defp composition_view(view, {revision, status}, actors) do
    view
    |> Map.update!(:imported_layers, fn layers -> Enum.map(layers, &layer_view/1) end)
    |> Map.update!(:created_by, &composition_actor(&1, actors))
    |> Map.put(:effective_revision_id, revision)
    |> Map.put(:approval, approval(status))
  end

  defp layer_view(layer), do: Map.update!(layer, :catalog_revision, &catalog_revision/1)

  defp composition_actor(document, actors) do
    case CompositionActors.actor(document, actors) do
      nil -> nil
      actor -> Map.take(actor, [:kind, :id, :name])
    end
  end

  defp catalog_revision(nil), do: nil

  defp catalog_revision(source) do
    %{id: source.id, number: source.number, database: %{name: source.database.name}}
  end

  defp bases(org, mission, ids) do
    version = Compiler.compiler_version()

    from(link in EffectiveRevisionRow,
      join: revision in RevisionRow,
      on: revision.revision_id == link.revision_id,
      where:
        link.organization_id == ^org and link.mission_id == ^mission and
          link.composition_id in ^ids and is_nil(link.authored_head),
      distinct: link.composition_id,
      order_by: [
        desc: fragment("? = ?", link.compiler_version, ^version),
        desc: link.inserted_at,
        desc: link.revision_id
      ],
      select: {link.composition_id, {link.revision_id, revision.status}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp approval(status) when status in ["approved", "rejected", "withdrawn"], do: status
  defp approval(_status), do: "pending"

  defp take_page(rows, size, basis, key) do
    {page, extra} = Enum.split(rows, size)
    next = if extra != [], do: encode_cursor(key.(List.last(page)), basis)
    {page, next}
  end

  defp encode_cursor(value, basis) do
    [value, fingerprint(basis)]
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  defp decode_cursor(nil, _basis, _kind), do: {:ok, nil}

  defp decode_cursor(token, basis, kind) when is_binary(token) and byte_size(token) <= 2_048 do
    with {:ok, bytes} <- Base.url_decode64(token, padding: false),
         {:ok, [value, hash]} <- Jason.decode(bytes),
         true <- hash == fingerprint(basis),
         {:ok, position} <- cursor_position(value, kind) do
      {:ok, position}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  defp decode_cursor(_token, _basis, _kind), do: {:error, :invalid_cursor}

  defp cursor_position(index, :index)
       when is_integer(index) and index > 0 and index <= 2_147_483_647,
       do: {:ok, index}

  defp cursor_position([first, id] = key, :key) when is_binary(first) and is_binary(id) do
    if :binary.match(first <> id, <<0>>) == :nomatch, do: {:ok, key}, else: :error
  end

  defp cursor_position([first, id] = key, :time) do
    with {:ok, _key} <- cursor_position(key, :key),
         {:ok, at, _offset} <- DateTime.from_iso8601(first),
         do: {:ok, {at, id}}
  end

  defp cursor_position(_other, _kind), do: :error

  defp fingerprint(basis) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary(basis, [:deterministic]))
    |> Base.url_encode64(padding: false)
  end
end
