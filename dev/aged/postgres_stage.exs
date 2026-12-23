defmodule Aged.PostgresStage do
  @moduledoc """
  Writes a day's table rows as COPY text files under `stage/<table>/<day>.tsv` and loads them with
  `psql \\copy` (indexes and constraints stay on). A table's column list is fixed by its first row; a
  later row with other keys is a recipe bug and stops the build.
  """

  alias Cadence.History.Copy

  def write_day(stage, day, tables) do
    for {table, rows} <- tables, rows != [], do: write_table(stage, day, table, rows)
    :ok
  end

  defp write_table(stage, day, table, rows) do
    columns = rows |> hd() |> Map.keys() |> Enum.sort()
    dir = Path.join(stage, table)
    File.mkdir_p!(dir)
    check_columns(Path.join(dir, "columns"), columns)
    file = Path.join(dir, "#{String.pad_leading(Integer.to_string(day), 3, "0")}.tsv")

    File.open!(file, [:write, :raw, :delayed_write], fn io ->
      Enum.each(rows, &write_row(io, table, columns, &1))
    end)
  end

  defp check_columns(path, columns) do
    case File.read(path) do
      {:ok, text} ->
        ^columns = text |> String.split(",", trim: true) |> Enum.map(&String.to_atom/1)

      {:error, :enoent} ->
        File.write!(path, Enum.join(columns, ","))
    end
  end

  defp write_row(io, table, columns, row) do
    if row |> Map.keys() |> Enum.sort() != columns,
      do: raise("#{table}: row keys differ from the first row")

    :ok = IO.binwrite(io, Copy.line(columns, row))
  end

  @doc """
  Loads every staged table (in the given order) and returns `%{table => rows}`. An element of `order`
  that is a list of tables is loaded in one transaction (tables whose foreign keys point at each other).
  """
  def load(stage, order, psql_args) do
    Enum.reduce(order, %{}, fn entry, acc ->
      tables = entry |> List.wrap() |> Enum.filter(&File.dir?(Path.join(stage, &1)))
      if tables == [], do: acc, else: Map.merge(acc, load_group(stage, tables, psql_args))
    end)
  end

  defp load_group(stage, tables, psql_args) do
    started = System.monotonic_time(:millisecond)

    commands =
      for table <- tables, file <- table_files(stage, table) do
        columns =
          stage
          |> Path.join(table)
          |> Path.join("columns")
          |> File.read!()
          |> String.split(",", trim: true)

        {table, "\\copy #{table} (#{Enum.join(columns, ", ")}) from '#{file}'"}
      end

    args = Enum.flat_map(commands, fn {_table, command} -> ["-c", command] end)

    {out, status} =
      System.cmd("psql", psql_args ++ ["-v", "ON_ERROR_STOP=1", "--single-transaction"] ++ args,
        stderr_to_stdout: true
      )

    if status != 0, do: raise("COPY #{Enum.join(tables, ", ")} failed: #{out}")

    for table <- tables, into: %{} do
      {count, 0} = System.cmd("psql", psql_args ++ ["-Atc", "select count(*) from #{table}"])

      IO.puts(
        "  loaded #{table}: #{String.trim(count)} rows (group #{System.monotonic_time(:millisecond) - started} ms)"
      )

      {table, String.to_integer(String.trim(count))}
    end
  end

  defp table_files(stage, table) do
    dir = Path.join(stage, table)

    dir
    |> File.ls!()
    |> Enum.filter(&String.ends_with?(&1, ".tsv"))
    |> Enum.sort()
    |> Enum.map(&Path.join(dir, &1))
  end
end
