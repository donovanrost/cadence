defmodule Cadence.History.Copy do
  @moduledoc """
  Encodes rows as PostgreSQL `COPY ... FROM STDIN` text (tab separated, `\\N` for null).

  Values: strings, integers, floats, booleans, `NaiveDateTime`, lists of strings (array literals) and
  maps (jsonb text). Anything else is a recipe bug and raises.
  """

  @doc "One row as a line, columns in the given order."
  @spec line([atom()], map()) :: iodata()
  def line(columns, row) do
    [Enum.intersperse(Enum.map(columns, &field(Map.fetch!(row, &1))), ?\t), ?\n]
  end

  @doc "The `\\copy` column list for a table."
  @spec column_list([atom()]) :: binary()
  def column_list(columns), do: "(" <> Enum.map_join(columns, ", ", &Atom.to_string/1) <> ")"

  defp field(nil), do: "\\N"
  defp field(true), do: "t"
  defp field(false), do: "f"
  defp field(value) when is_integer(value), do: Integer.to_string(value)
  defp field(value) when is_float(value), do: Float.to_string(value)
  defp field(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)
  defp field(value) when is_binary(value), do: escape(value)
  defp field(value) when is_map(value), do: value |> Jason.encode!() |> escape()
  defp field(value) when is_list(value), do: value |> array() |> escape()

  defp array(values) do
    "{" <> Enum.map_join(values, ",", &array_item/1) <> "}"
  end

  defp array_item(value) when is_binary(value),
    do: "\"" <> String.replace(value, ["\\", "\""], &("\\" <> &1)) <> "\""

  defp escape(text) do
    String.replace(text, ["\\", "\t", "\n", "\r"], fn
      "\\" -> "\\\\"
      "\t" -> "\\t"
      "\n" -> "\\n"
      "\r" -> "\\r"
    end)
  end
end
