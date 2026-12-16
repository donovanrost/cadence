defmodule Cadence.Telemetry.Storage.Storage.QuestDB.SQL do
  @moduledoc """
  SQL literal helpers for Cadence-owned QuestDB statements.

  QuestDB's HTTP `/exec` takes no bind parameters, so a statement's `$n` placeholders are rendered
  client-side by `render/2`, in **one pass** over the statement (#1242): each placeholder is
  replaced by its parameter's literal once, and text a literal inserted is never scanned again. A
  value containing `$1` or a quote therefore stays inside its own quoted literal and can't change
  the statement's structure, which the tenant predicates (`organization_id = ...`,
  `mission_id = ...`) rely on.
  """

  @placeholder ~r/\$(\d+)/

  @doc """
  Renders `sql`'s `$1..$n` placeholders with `params`' literals in one pass. A placeholder with no
  parameter raises: a statement is never sent half-rendered.
  """
  @spec render(binary(), [term()]) :: binary()
  def render(sql, params) when is_binary(sql) and is_list(params) do
    values = List.to_tuple(params)

    Regex.replace(@placeholder, sql, fn _match, index ->
      position = String.to_integer(index)

      if position < 1 or position > tuple_size(values),
        do: raise(ArgumentError, "SQL placeholder $#{position} has no parameter"),
        else: literal(elem(values, position - 1))
    end)
  end

  @spec literal(term()) :: binary()
  def literal(nil), do: "NULL"

  def literal(%NaiveDateTime{} = datetime),
    do: quote_string(NaiveDateTime.to_iso8601(datetime) <> "Z")

  def literal(%DateTime{} = datetime), do: datetime |> DateTime.to_iso8601() |> quote_string()
  def literal(value) when is_binary(value), do: quote_string(value)
  def literal(value) when is_boolean(value), do: if(value, do: "true", else: "false")
  def literal(value) when is_integer(value) or is_float(value), do: to_string(value)

  @spec quote_string(binary()) :: binary()
  def quote_string(value) when is_binary(value) do
    "'" <> String.replace(value, "'", "''") <> "'"
  end
end
