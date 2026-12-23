defmodule Cadence.Platform.BulkInsert do
  @moduledoc false

  alias Cadence.Platform.Repo
  alias Ecto.Changeset

  @batch_size 500

  @doc "Inserts a bounded batch using one array per varying column and one bind per shared value."
  def insert!(schema, rows, shared \\ []) do
    shared_fields = Keyword.keys(shared)
    fields = schema.__schema__(:fields) -- shared_fields
    columns = Enum.map(fields, &column_values(rows, &1))
    params = columns ++ Enum.map(Keyword.values(shared), &postgres_value/1)
    source = schema.__schema__(:source)
    # Tables live in their layer's schema, and nothing resolves an unqualified name.
    table = "#{schema.__schema__(:prefix)}.#{source}"

    Repo.query!(insert_sql(table, schema, fields, shared_fields), params, source: source).num_rows
  end

  # For caller-assigned keys. The changeset supplies casts, defaults and validation before SQL.
  #
  # `arrays: true` (with `on_conflict: :nothing` and a `conflict_target`) sends one array per
  # column, as `insert!/3` does, instead of one bind per value: a run of a thousand rows of nineteen
  # columns is nineteen binds, not 19,000 that Ecto dumps one by one (QA-MS3b03).
  def changesets(schema, changesets, opts \\ []) do
    {arrays?, opts} = Keyword.pop(opts, :arrays, false)
    fields = schema.__schema__(:fields)
    now = DateTime.utc_now()

    with {:ok, rows} <- rows(changesets, fields, now) do
      count =
        rows
        |> Enum.reverse()
        |> Enum.chunk_every(@batch_size)
        |> Enum.reduce(0, fn chunk, count ->
          count + insert_chunk(schema, chunk, fields, opts, arrays?)
        end)

      {:ok, count}
    end
  end

  defp insert_chunk(schema, chunk, _fields, opts, false) do
    {inserted, nil} = Repo.insert_all(schema, chunk, opts)
    inserted
  end

  defp insert_chunk(schema, chunk, fields, opts, true) do
    :nothing = Keyword.fetch!(opts, :on_conflict)
    target = Keyword.fetch!(opts, :conflict_target)
    columns = Enum.map(fields, &column_values(chunk, &1))
    source = schema.__schema__(:source)
    table = "#{schema.__schema__(:prefix)}.#{source}"

    sql =
      insert_sql(table, schema, fields, []) <>
        " ON CONFLICT (#{Enum.join(target, ", ")}) DO NOTHING"

    Repo.query!(sql, columns, source: source).num_rows
  end

  defp rows(changesets, fields, now) do
    Enum.reduce_while(changesets, {:ok, []}, fn changeset, {:ok, rows} ->
      case Changeset.apply_action(changeset, :insert) do
        {:ok, row} ->
          row =
            row
            |> Map.take(fields)
            |> Map.replace_lazy(:inserted_at, &(&1 || now))
            |> Map.replace_lazy(:updated_at, &(&1 || now))

          {:cont, {:ok, [row | rows]}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp insert_sql(table, schema, fields, shared_fields) do
    arrays =
      fields
      |> Enum.with_index(1)
      |> Enum.map_join(", ", fn {field, index} ->
        "$#{index}::#{column_type(schema, field)}[]"
      end)

    shared =
      shared_fields
      |> Enum.with_index(length(fields) + 1)
      |> Enum.map_join(fn {field, index} -> ", $#{index}::#{column_type(schema, field)}" end)

    columns = Enum.join(fields ++ shared_fields, ", ")
    "INSERT INTO #{table} (#{columns}) SELECT batch.*#{shared} FROM unnest(#{arrays}) AS batch"
  end

  defp column_values(rows, field),
    do: Enum.map(rows, &postgres_value(Map.fetch!(&1, field)))

  defp postgres_value(%DateTime{} = value), do: DateTime.to_naive(value)
  defp postgres_value(value), do: value

  defp column_type(schema, field) do
    case schema.__schema__(:type, field) do
      :string -> "text"
      :integer -> "bigint"
      :float -> "double precision"
      :boolean -> "boolean"
      :map -> "jsonb"
      :utc_datetime_usec -> "timestamp"
    end
  end
end
