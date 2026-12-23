defmodule Cadence.Platform.Observability.AreaAttribution do
  @moduledoc """
  Which product area a piece of work belongs to, as the span attribute `cadence.area` (QA F3b).

  One deployable, one `service.name`; cost is split by area with this attribute instead. The value
  is the name of one of the ADR-026 areas (`fleet`, `commanding`, `platform`, ...), `web` (set by
  the console edge, not here) or the visible `unknown`; a span is never left without one.

  Platform names no area: the areas are read from the architecture's area list
  (`Cadence.Platform.Architecture.AreaMap.areas/0`) as data. Every area's Postgres schema carries
  the area's name (CLAUDE.md, "Per area"), so the rule for a query is exact and needs no table list.

  ## Rule for a statement

  The area of a query is the schema of the first relation it names: Ecto renders every area's
  tables schema-qualified (`FROM "fleet"."spacecraft"`, `INSERT INTO "commanding"."..."`), so the
  first `"<area>".` in the SQL text is the FROM or write target, i.e. the data the statement is
  about. A join into the fleet directory views (also schema `fleet`) after a `"telemetry".` FROM is
  therefore the telemetry area's query. A statement naming no area schema (transaction control,
  `SELECT 1`, an unqualified raw query) is `unknown`.

  ## Cost

  One `:binary.match/2` over the statement with a precompiled pattern (Aho-Corasick) and a map
  lookup; no regex, no allocation per query beyond the sub-binary. Measured in the unit test file.
  """

  alias Cadence.Platform.Architecture.AreaMap

  @unknown "unknown"
  @pattern_key {__MODULE__, :patterns}

  @doc "The value of a span whose area is not known."
  @spec unknown() :: String.t()
  def unknown, do: @unknown

  @doc "The area names (strings), one per ADR-026 area."
  @spec areas() :: [String.t()]
  def areas, do: Enum.map(AreaMap.areas(), &Atom.to_string/1)

  @doc "The area of a SQL statement by its first schema-qualified relation, or `\"unknown\"`."
  @spec of_statement(term()) :: String.t()
  def of_statement(statement) when is_binary(statement) do
    {pattern, by_match, _names} = patterns()

    case :binary.match(statement, pattern) do
      {start, length} -> Map.get(by_match, binary_part(statement, start, length), @unknown)
      :nomatch -> @unknown
    end
  end

  def of_statement(_statement), do: @unknown

  @doc """
  The area named `name` (a lower-case, underscored area name such as `"contact_planning"`), or
  `"unknown"` for anything else.
  """
  @spec of_name(term()) :: String.t()
  def of_name(name) when is_binary(name) do
    {_pattern, _by_match, names} = patterns()
    if MapSet.member?(names, name), do: name, else: @unknown
  end

  def of_name(_name), do: @unknown

  defp patterns do
    case :persistent_term.get(@pattern_key, nil) do
      nil ->
        by_match = Map.new(areas(), fn area -> {~s("#{area}".), area} end)
        built = {:binary.compile_pattern(Map.keys(by_match)), by_match, MapSet.new(areas())}
        :persistent_term.put(@pattern_key, built)
        built

      built ->
        built
    end
  end
end
