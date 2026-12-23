defmodule Cadence.Telemetry.AlarmList do
  @moduledoc """
  The mission's alarms for operators (#794): the live monitoring alarms the runtime keeps in
  `semantic_latest_alarm_states` (#451 T3c; it read the ground limit states before), each with its
  point's name, unit and description and when it entered its current state (`first_crossed_at`).
  Severity uses the console vocabulary: `critical | caution | nominal`, from the alarm level
  (`Telemetry.Semantics.AlarmLevel`).

  What a live alarm does not carry is `null` on the wire: the sampled `value` (a state is written
  on a transition, not the value that caused it), `condition` and `limit_set_name` (ground-limit
  words), and `thresholds` (a rule is not a red/yellow pair).
  """

  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftMetadata
  alias Cadence.Telemetry.AlarmList.StatePage
  alias Cadence.Telemetry.PointCatalog
  alias Cadence.Telemetry.PointInfo
  alias Cadence.Telemetry.Semantics.Contracts.AlarmLevel

  @default_limit 100
  @max_limit 200

  @doc """
  One page of alarms, in the list's order, and the cursor of the next.

  Options: `:spacecraft_id`, `:state` (`"active" | "nominal" | "all"`, default
  `"active"`), `:severity` (`"critical" | "caution"`), `:query`, `:point_id` (exactly that
  point), `:plane` (the spacecraft in that orbital plane, from spacecraft metadata),
  `:exclude_spacecraft_id`, `:limit` (1 to #{@max_limit}, default #{@default_limit}), `:cursor`
  (a previous page's `next_cursor`).

  The filters, the order and the page are SQL (`Cadence.Telemetry.AlarmList.StatePage`), so a page
  costs the page, not the fleet; the point catalog is read once for the names. `total` counts the
  rows matching the filters, whatever the page; `summary` counts every active alarm of the mission.
  """
  @spec load(binary(), binary(), map()) :: {:ok, map()} | {:error, :invalid_cursor}
  def load(organization_id, mission_id, filters) do
    limit = filters |> Map.get(:limit) |> page_size()

    with {:ok, after_key} <- decode_cursor(filters[:cursor]) do
      points = PointCatalog.list_points(organization_id, mission_id)
      sql_filters = sql_filters(organization_id, mission_id, filters, points)

      {states, more?} =
        case StatePage.rows(organization_id, mission_id, sql_filters, after_key, limit) do
          states when length(states) > limit -> {Enum.take(states, limit), true}
          states -> {states, false}
        end

      by_parameter = Map.new(points, &{&1.parameter_id, &1})
      info = if states == [], do: %{}, else: PointInfo.by_id(organization_id, mission_id, points)

      {:ok,
       %{
         observed_at: DateTime.utc_now(),
         summary: StatePage.summary(organization_id, mission_id),
         total: StatePage.count(organization_id, mission_id, sql_filters),
         next_cursor: if(more?, do: states |> List.last() |> StatePage.key() |> encode_cursor()),
         alarms: Enum.map(states, &alarm(&1, by_parameter, info))
       }}
    end
  end

  @doc """
  The alarm one spacecraft's screen is about (the context read of Investigate, History and the
  phone): the row of its active alarms the console's own pick takes. `hints` are `:alarm` (the
  row's id) and `:point` (its point id), tried in that order; without a hint, or when none matches,
  the worst active alarm (the list's first row). `nil` when the spacecraft has none.

  One craft's rows only (the one worst row without hints, at most a page with them); no mission
  counts, no summary.
  """
  @spec pick(binary(), binary(), binary(), map()) :: map() | nil
  def pick(organization_id, mission_id, spacecraft_id, hints) do
    points = PointCatalog.list_points(organization_id, mission_id)
    filters = %{state: "active", spacecraft_id: spacecraft_id}
    sql_filters = sql_filters(organization_id, mission_id, filters, points)
    hinted? = hints[:alarm] not in [nil, ""] or hints[:point] not in [nil, ""]
    limit = if hinted?, do: @max_limit, else: 1

    case StatePage.rows(organization_id, mission_id, sql_filters, nil, limit) do
      [] ->
        nil

      states ->
        by_parameter = Map.new(points, &{&1.parameter_id, &1})
        info = PointInfo.by_id(organization_id, mission_id, points)
        alarms = states |> Enum.take(limit) |> Enum.map(&alarm(&1, by_parameter, info))

        named(alarms, hints[:alarm], & &1.id) || named(alarms, hints[:point], & &1.point_id) ||
          hd(alarms)
    end
  end

  defp named(_alarms, hint, _key) when hint in [nil, ""], do: nil
  defp named(alarms, hint, key), do: Enum.find(alarms, &(key.(&1) == hint))

  @doc """
  The query "the sisters of this spacecraft's alarm" stands for: its plane and the point of its picked
  alarm (`pick/4`, same hints). `:none` when it has no alarm or no plane, so nothing is a sister.
  """
  @spec sister_scope(binary(), binary(), binary(), map()) ::
          {:ok, %{plane: integer(), point_id: binary()}} | :none
  def sister_scope(organization_id, mission_id, spacecraft_id, hints) do
    with %{point_id: point_id} <- pick(organization_id, mission_id, spacecraft_id, hints),
         plane when is_integer(plane) <- plane_of(organization_id, mission_id, spacecraft_id) do
      {:ok, %{plane: plane, point_id: point_id}}
    else
      _none -> :none
    end
  end

  @doc "The orbital plane of a spacecraft (`nil` when it has none)."
  @spec plane_of(binary(), binary(), binary()) :: integer() | nil
  def plane_of(organization_id, mission_id, spacecraft_id) do
    {:ok, found} = Spacecraft.fetch_spacecrafts(organization_id, mission_id, [spacecraft_id])

    case found do
      %{^spacecraft_id => craft} -> SpacecraftMetadata.integer(craft.metadata, "plane")
      _none -> nil
    end
  end

  @doc """
  How many other spacecraft of this one's plane have an active alarm on the point (the phone's
  "N sisters out of limits"). `%{plane: nil, total: 0}` when the spacecraft has no plane.
  """
  @spec sister_total(binary(), binary(), binary(), binary()) ::
          %{plane: integer() | nil, total: non_neg_integer()}
  def sister_total(organization_id, mission_id, spacecraft_id, point_id) do
    plane = plane_of(organization_id, mission_id, spacecraft_id)

    if is_nil(plane) do
      %{plane: nil, total: 0}
    else
      points = PointCatalog.list_points(organization_id, mission_id)

      filters =
        sql_filters(
          organization_id,
          mission_id,
          %{
            state: "active",
            point_id: point_id,
            plane: plane,
            exclude_spacecraft_id: spacecraft_id
          },
          points
        )

      %{plane: plane, total: StatePage.count(organization_id, mission_id, filters)}
    end
  end

  @doc "The first `limit` other spacecraft of the plane alarming on the point, in the list's order."
  @spec sister_ids(binary(), binary(), binary(), binary(), integer(), pos_integer()) :: [binary()]
  def sister_ids(organization_id, mission_id, spacecraft_id, point_id, plane, limit) do
    filters = %{
      state: "active",
      point_id: point_id,
      plane: plane,
      exclude_spacecraft_id: spacecraft_id,
      limit: limit
    }

    case load(organization_id, mission_id, filters) do
      {:ok, %{alarms: alarms}} -> alarms |> Enum.map(& &1.spacecraft_id) |> Enum.uniq()
      {:error, _reason} -> []
    end
  end

  defp alarm(state, by_parameter, info) do
    point = Map.get(by_parameter, state.parameter_id)
    point_id = (point && point.point_id) || state.parameter_id

    %{
      id: state.transition_id || Integer.to_string(state.id),
      spacecraft_id: state.spacecraft_id,
      point_id: point_id,
      point_name: (point && Map.get(point, :point_name)) || point_id,
      subsystem: subsystem(point_id),
      severity: severity(state.effective_state),
      active?: AlarmLevel.alarming?(state.effective_state),
      limit_state: nil,
      evaluated_value: nil,
      limit_set_name: nil,
      thresholds: nil,
      first_crossed_at: state.receipt_time,
      generation_time: state.generation_time,
      receipt_time: state.receipt_time
    }
    |> Map.merge(Map.get(info, point_id, PointInfo.unknown()))
  end

  defp subsystem(point_id) do
    point_id |> String.split([".", "/", ":"], parts: 2) |> List.first()
  end

  defp severity(state) do
    case AlarmLevel.level(state) do
      :critical -> :critical
      :caution -> :caution
      _other -> :nominal
    end
  end

  defp sql_filters(organization_id, mission_id, filters, points) do
    by_point = Map.new(points, &{&1.point_id, &1.parameter_id})

    %{
      state: filters[:state] || "active",
      severity: filters[:severity],
      spacecraft_id: filters[:spacecraft_id],
      parameter_ids: point_parameters(by_point, filters[:point_id]),
      query: filters[:query],
      query_parameter_ids: matching_parameters(points, filters[:query]),
      exclude_spacecraft_id: filters[:exclude_spacecraft_id],
      spacecraft_ids: plane_spacecraft(organization_id, mission_id, filters[:plane])
    }
  end

  # The parameter of the point asked for (the point itself when the catalog does not map it).
  defp point_parameters(_by_point, value) when value in [nil, "", "all"], do: nil
  defp point_parameters(by_point, point_id), do: [Map.get(by_point, point_id) || point_id]

  # The parameters whose point's id, name or subsystem contains the query.
  defp matching_parameters(_points, value) when value in [nil, ""], do: []

  defp matching_parameters(points, query) do
    needle = String.downcase(query)

    for point <- points,
        is_binary(point.parameter_id),
        Enum.any?([point.point_id, Map.get(point, :point_name)], fn text ->
          is_binary(text) and String.contains?(String.downcase(text), needle)
        end),
        do: point.parameter_id
  end

  defp page_size(limit) when is_integer(limit) and limit in 1..@max_limit, do: limit
  defp page_size(_limit), do: @default_limit

  # The cursor is the sort key of the page's last row: rows that appear or clear between pages
  # neither repeat nor skip a row that stays.
  defp encode_cursor(key),
    do: key |> :erlang.term_to_binary() |> Base.url_encode64(padding: false)

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(cursor) when is_binary(cursor) and byte_size(cursor) <= 1_024 do
    with {:ok, binary} <- Base.url_decode64(cursor, padding: false),
         {:ok, key} <- safe_term(binary),
         {severity, received, spacecraft, point}
         when is_integer(severity) and is_integer(received) and is_binary(spacecraft) and
                is_binary(point) <- key do
      {:ok, key}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  defp decode_cursor(_cursor), do: {:error, :invalid_cursor}

  defp safe_term(binary) do
    {:ok, :erlang.binary_to_term(binary, [:safe])}
  rescue
    ArgumentError -> :error
  end

  # A plane is its spacecraft (an empty plane matches nothing); no plane is no restriction.
  defp plane_spacecraft(_organization_id, _mission_id, nil), do: nil

  defp plane_spacecraft(organization_id, mission_id, plane) when is_integer(plane) do
    Directory.ids_in_plane(organization_id, mission_id, plane)
  end
end
