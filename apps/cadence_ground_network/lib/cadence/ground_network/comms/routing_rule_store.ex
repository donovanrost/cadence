defmodule Cadence.GroundNetwork.Comms.RoutingRuleStore do
  @moduledoc """
  Persistence boundary for Routing Rules and their append-only events.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.GroundNetwork.Comms.{RoutingRuleEvent, RoutingRuleEventRow, RoutingRuleRow}

  alias Cadence.GroundNetwork.Comms.RoutingRuleStore.Batch
  alias Cadence.GroundNetwork.Comms.{TransportStore, UplinkGateway}

  alias Cadence.GroundNetwork.LinkProfiles.Contracts.{LinkAssignment, PathTemplate}
  alias Cadence.GroundNetwork.LinkProfiles.{LinkAssignmentStore, PathTemplateStore, ProfileStore}

  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Platform.BulkLookup
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Repo

  @materialized_keys ["materialized_link_assignment_ids", "materialized_path_template_ids"]

  @spec create_routing_rule(binary(), RoutingRule.t(), keyword()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def create_routing_rule(organization_id, %RoutingRule{} = routing_rule, opts \\ [])
      when is_binary(organization_id) and is_list(opts) do
    transaction_result =
      Repo.transaction(fn ->
        with {:ok, scoped_rule} <- put_organization_scope(routing_rule, organization_id),
             {:ok, _mission} <-
               Missions.fetch_mission(scoped_rule.organization_id, scoped_rule.mission_id),
             {:ok, prepared_rule} <- prepare_rule(scoped_rule),
             {:ok, materialized_rule} <- materialize_runtime_compatibility(prepared_rule),
             {:ok, _row} <- Repo.insert(RoutingRuleRow.changeset(materialized_rule)),
             {:ok, _created_event} <- append_event(materialized_rule, :created, opts),
             {:ok, _materialized_event} <- append_event(materialized_rule, :materialized, opts) do
          materialized_rule
        else
          {:error, %Changeset{} = changeset} -> Repo.rollback(changeset)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case transaction_result do
      {:ok, %RoutingRule{} = rule} ->
        fetch_routing_rule(rule.organization_id, rule.mission_id, rule.routing_rule_id)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec update_routing_rule(binary(), binary(), binary(), map(), keyword()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def update_routing_rule(organization_id, mission_id, routing_rule_id, attrs, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) and
             is_map(attrs) and is_list(opts) do
    case fetch_routing_rule(organization_id, mission_id, routing_rule_id) do
      {:ok, current_rule} -> update_from(current_rule, attrs, opts)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Creates or updates a materialized route to match `desired` (by its deterministic id),
  reviving it when it was archived. Returns what happened. `also:` names fields beyond the
  route's own to keep in step (a spacecraft's extra route keeps its written document in
  `:metadata`); by default only the route fields count.
  """
  @spec put_route(binary(), RoutingRule.t(), keyword()) ::
          {:ok, RoutingRule.t(), :created | :updated | :unchanged} | {:error, term()}
  def put_route(organization_id, %RoutingRule{} = desired, opts \\ []) do
    case fetch_routing_rule_state(organization_id, desired.mission_id, desired.routing_rule_id) do
      {:error, :routing_rule_not_found} ->
        with {:ok, rule} <- create_routing_rule(organization_id, desired, opts),
             do: {:ok, rule, :created}

      {:ok, current} ->
        refresh_route(current, desired, opts)
    end
  end

  @route_fields [
    :display_name,
    :purpose_label,
    :direction,
    :transport_id,
    :transport_version,
    :role,
    :spacecraft_type_id,
    :spacecraft_type_version
  ]

  defp refresh_route(current, desired, opts) do
    {also, opts} = Keyword.pop(opts, :also, [])
    fields = @route_fields ++ also

    if same_route?(current, desired, fields) do
      {:ok, current, :unchanged}
    else
      with {:ok, rule} <- update_from(current, route_attrs(desired, fields), opts),
           do: {:ok, rule, :updated}
    end
  end

  defp same_route?(current, desired, fields) do
    current.lifecycle_state == :active and current.enabled? and
      Map.take(current, fields) == Map.take(desired, fields)
  end

  defp route_attrs(desired, fields) do
    desired
    |> Map.take(fields)
    |> Map.merge(%{lifecycle_state: :active, enabled?: true})
  end

  defp update_from(%RoutingRule{} = current_rule, attrs, opts) do
    transaction_result =
      Repo.transaction(fn ->
        with {:ok, next_rule} <- build_next_rule(current_rule, attrs),
             :ok <- retire_materialized(current_rule),
             {:ok, prepared_rule} <- prepare_rule(next_rule),
             {:ok, materialized_rule} <- materialize_runtime_compatibility(prepared_rule),
             {:ok, _count} <- update_rule_row(materialized_rule),
             {:ok, _event} <- append_event(materialized_rule, :updated, opts) do
          materialized_rule
        else
          {:error, %Changeset{} = changeset} -> Repo.rollback(changeset)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case transaction_result do
      {:ok, %RoutingRule{lifecycle_state: :archived} = rule} ->
        fetch_routing_rule_state(rule.organization_id, rule.mission_id, rule.routing_rule_id)

      {:ok, %RoutingRule{} = rule} ->
        fetch_routing_rule(rule.organization_id, rule.mission_id, rule.routing_rule_id)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec set_routing_rule_enabled(binary(), binary(), binary(), boolean(), keyword()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def set_routing_rule_enabled(organization_id, mission_id, routing_rule_id, enabled?, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) and
             is_boolean(enabled?) and is_list(opts) do
    event_type = if enabled?, do: :enabled, else: :disabled

    with {:ok, %RoutingRule{} = rule} <-
           update_routing_rule(
             organization_id,
             mission_id,
             routing_rule_id,
             %{enabled?: enabled?},
             Keyword.put(opts, :event_type, event_type)
           ) do
      {:ok, rule}
    end
  end

  @spec archive_routing_rule(binary(), binary(), binary(), map(), keyword()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def archive_routing_rule(
        organization_id,
        mission_id,
        routing_rule_id,
        metadata_patch \\ %{},
        opts \\ []
      )
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) and
             is_map(metadata_patch) and is_list(opts) do
    update_routing_rule(
      organization_id,
      mission_id,
      routing_rule_id,
      %{
        lifecycle_state: :archived,
        enabled?: false,
        metadata_patch: Map.put(metadata_patch, "archived_at", DateTime.utc_now())
      },
      Keyword.put(opts, :event_type, :archived)
    )
  end

  @spec fetch_routing_rule(binary(), binary(), binary()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def fetch_routing_rule(organization_id, mission_id, routing_rule_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) do
    case Repo.get_by(RoutingRuleRow,
           organization_id: organization_id,
           mission_id: mission_id,
           routing_rule_id: routing_rule_id
         ) do
      nil ->
        {:error, :routing_rule_not_found}

      %RoutingRuleRow{lifecycle_state: "archived"} ->
        {:error, :routing_rule_not_found}

      %RoutingRuleRow{} = row ->
        {:ok, RoutingRuleRow.to_domain(row)}
    end
  end

  @spec fetch_routing_rule_state(binary(), binary(), binary()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def fetch_routing_rule_state(organization_id, mission_id, routing_rule_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) do
    case Repo.get_by(RoutingRuleRow,
           organization_id: organization_id,
           mission_id: mission_id,
           routing_rule_id: routing_rule_id
         ) do
      nil -> {:error, :routing_rule_not_found}
      %RoutingRuleRow{} = row -> {:ok, RoutingRuleRow.to_domain(row)}
    end
  end

  @doc """
  How many of the mission's active spacecraft have no active, enabled routing rule, in one
  statement over the fleet and the rules.
  """
  @spec count_without_usable_rule(binary(), binary()) :: non_neg_integer()
  def count_without_usable_rule(organization_id, mission_id) do
    routed =
      organization_id
      |> usable_rules(mission_id)
      |> distinct(true)
      |> select([rule], %{spacecraft_id: rule.spacecraft_id})

    organization_id
    |> Spacecraft.active_fleet_query(mission_id)
    |> join(:left, [craft], rule in subquery(routed),
      on: rule.spacecraft_id == craft.spacecraft_id
    )
    |> where([_craft, rule], is_nil(rule.spacecraft_id))
    |> select([craft], count(craft.spacecraft_id))
    |> Repo.one()
  end

  @doc """
  The ids of the mission's usable routes (active and enabled rules) of its active spacecraft, in
  one statement joined to the fleet: the rows are the routes, and an archived spacecraft's routes
  never leave the database.
  """
  @spec usable_route_ids(binary(), binary()) :: [binary()]
  def usable_route_ids(organization_id, mission_id) do
    organization_id
    |> usable_rules(mission_id)
    |> join(
      :inner,
      [rule],
      craft in subquery(Spacecraft.active_fleet_query(organization_id, mission_id)),
      on: craft.spacecraft_id == rule.spacecraft_id
    )
    |> select([rule], rule.routing_rule_id)
    |> Repo.all()
  end

  @doc "How many active, enabled routing rules each of `spacecraft_ids` has: `%{id => count}`."
  @spec usable_rule_counts(binary(), binary(), [binary()]) :: %{binary() => pos_integer()}
  def usable_rule_counts(_organization_id, _mission_id, []), do: %{}

  def usable_rule_counts(organization_id, mission_id, spacecraft_ids) do
    organization_id
    |> usable_rules(mission_id)
    |> where([rule], rule.spacecraft_id in ^spacecraft_ids)
    |> group_by([rule], rule.spacecraft_id)
    |> select([rule], {rule.spacecraft_id, count(rule.routing_rule_id)})
    |> Repo.all()
    |> Map.new()
  end

  defp usable_rules(organization_id, mission_id) do
    from(rule in RoutingRuleRow,
      where:
        rule.organization_id == ^organization_id and rule.mission_id == ^mission_id and
          rule.lifecycle_state == "active" and rule.enabled
    )
  end

  @spec list_routing_rules(binary(), binary()) :: [RoutingRule.t()]
  def list_routing_rules(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state != "archived"
    )
    |> order_by([row], asc: row.spacecraft_id, asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
  end

  @doc """
  The mission's routing rules (not archived) that run over one of `transport_ids` or are pinned to
  one of `station_ids`, in `list_routing_rules/2`'s order: what a transport's or a station's uses
  read, not the whole mission's rules.
  """
  @spec list_routing_rules_using(binary(), binary(), [binary()], [binary()]) :: [RoutingRule.t()]
  def list_routing_rules_using(_organization_id, _mission_id, [], []), do: []

  def list_routing_rules_using(organization_id, mission_id, transport_ids, station_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(transport_ids) and
             is_list(station_ids) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state != "archived" and
        (row.transport_id in ^transport_ids or row.ground_station_id in ^station_ids)
    )
    |> order_by([row], asc: row.spacecraft_id, asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
  end

  @doc """
  The mission's extra routes: active routing rules a spacecraft has of its own (`origin: spacecraft`),
  in `list_routing_rules/2`'s order.
  """
  @spec list_extra_route_rules(binary(), binary()) :: [RoutingRule.t()]
  def list_extra_route_rules(organization_id, mission_id) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state == "active" and row.origin == "spacecraft"
    )
    |> order_by([row], asc: row.spacecraft_id, asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
  end

  @doc """
  One page of a mission's current (not archived) routing rules with their spacecraft's name, in
  `{spacecraft name, rule name, id}` order, as one statement joined to the fleet directory view.
  `filters` may carry `:spacecraft_id`, `:transport_id`, `:direction` and `:role` (strings).
  """
  @spec page_routing_rules(binary(), binary(), map(), pos_integer(), non_neg_integer()) ::
          [{RoutingRule.t(), binary() | nil}]
  def page_routing_rules(organization_id, mission_id, filters, limit, offset) do
    organization_id
    |> listed_rules(mission_id, filters)
    |> join(:left, [rule], craft in "fleet_spacecraft_directory",
      prefix: "fleet",
      on:
        craft.organization_id == rule.organization_id and craft.mission_id == rule.mission_id and
          craft.spacecraft_id == rule.spacecraft_id
    )
    |> order_by([rule, craft],
      asc: coalesce(craft.display_name, ""),
      asc: coalesce(rule.display_name, ""),
      asc: rule.routing_rule_id
    )
    |> limit(^limit)
    |> offset(^offset)
    |> select([rule, craft], {rule, craft.display_name})
    |> Repo.all()
    |> Enum.map(fn {row, name} -> {RoutingRuleRow.to_domain(row), name} end)
  end

  @doc "How many current routing rules match `filters` (see `page_routing_rules/5`)."
  @spec count_listed_routing_rules(binary(), binary(), map()) :: non_neg_integer()
  def count_listed_routing_rules(organization_id, mission_id, filters) do
    organization_id
    |> listed_rules(mission_id, filters)
    |> Repo.aggregate(:count)
  end

  defp listed_rules(organization_id, mission_id, filters) do
    from(rule in RoutingRuleRow,
      where:
        rule.organization_id == ^organization_id and rule.mission_id == ^mission_id and
          rule.lifecycle_state != "archived"
    )
    |> filter_rules(:spacecraft_id, filters[:spacecraft_id])
    |> filter_rules(:transport_id, filters[:transport_id])
    |> filter_rules(:direction, filters[:direction])
    |> filter_rules(:role, filters[:role])
  end

  defp filter_rules(query, _field, nil), do: query
  defp filter_rules(query, field, value), do: where(query, [rule], field(rule, ^field) == ^value)

  @doc "Active routing rules per transport, one `GROUP BY`: `%{transport_id => count}`."
  @spec active_counts_by_transport(binary(), binary()) :: %{binary() => non_neg_integer()}
  def active_counts_by_transport(organization_id, mission_id) do
    organization_id
    |> active_rules(mission_id)
    |> group_by([rule], rule.transport_id)
    |> select([rule], {rule.transport_id, count(rule.routing_rule_id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Active routing rules grouped by transport, direction and role, one `GROUP BY`:
  `[%{transport_id, direction, role, enabled_count, disabled_count, spacecraft_count}]`.
  """
  @spec group_counts(binary(), binary()) :: [map()]
  def group_counts(organization_id, mission_id) do
    organization_id
    |> active_rules(mission_id)
    |> group_by([rule], [rule.transport_id, rule.direction, rule.role])
    |> select([rule], %{
      transport_id: rule.transport_id,
      direction: rule.direction,
      role: rule.role,
      enabled_count: filter(count(rule.routing_rule_id), rule.enabled),
      disabled_count: filter(count(rule.routing_rule_id), not rule.enabled),
      spacecraft_count: count(rule.spacecraft_id, :distinct)
    })
    |> Repo.all()
  end

  defp active_rules(organization_id, mission_id) do
    from(rule in RoutingRuleRow,
      where:
        rule.organization_id == ^organization_id and rule.mission_id == ^mission_id and
          rule.lifecycle_state == "active"
    )
  end

  @doc false
  def count_routes_to_repin(%Transport{} = transport) do
    transport
    |> routes_to_repin()
    |> Repo.aggregate(:count)
  end

  @doc "Refreshes current routes and their runtime references inside the transport write."
  def repin_active_transport_routes(%Transport{} = transport) do
    routes =
      transport
      |> routes_to_repin()
      |> order_by([row], asc: row.routing_rule_id)
      |> lock("FOR UPDATE")
      |> Repo.all()
      |> Enum.map(&RoutingRuleRow.to_domain/1)

    Batch.repin(transport, routes)
  end

  @doc """
  The routes `repin_active_transport_routes/1` would refresh, counted for each of a run's
  transports at once (QA-13401): `%{transport_id => count}` for the transports with a route to
  repin, given `{transport_id, next_version}` pairs.
  """
  @spec count_routes_to_repin_many(binary(), binary(), [{binary(), pos_integer()}]) :: %{
          binary() => pos_integer()
        }
  def count_routes_to_repin_many(_organization_id, _mission_id, []), do: %{}

  def count_routes_to_repin_many(organization_id, mission_id, versions) do
    organization_id
    |> mission_routes_to_repin(mission_id, versions)
    |> group_by([row], row.transport_id)
    |> select([row], {row.transport_id, count(row.routing_rule_id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "`repin_active_transport_routes/1` for a run's transports, in one pass over their routes."
  @spec repin_active_transport_routes_many([Transport.t()]) :: :ok | {:error, term()}
  def repin_active_transport_routes_many([]), do: :ok

  def repin_active_transport_routes_many([%Transport{} = first | _] = transports) do
    versions = Enum.map(transports, &{&1.transport_id, &1.version})

    routes =
      first.organization_id
      |> mission_routes_to_repin(first.mission_id, versions)
      |> order_by([row], asc: row.routing_rule_id)
      |> lock("FOR UPDATE")
      |> Repo.all()
      |> Enum.map(&RoutingRuleRow.to_domain/1)

    Batch.repin_many(Map.new(transports, &{&1.transport_id, &1}), routes)
  end

  # Active routes pinned to an older version than the one `versions` names for their transport.
  defp mission_routes_to_repin(organization_id, mission_id, versions) do
    {ids, numbers} = Enum.unzip(versions)

    from(row in RoutingRuleRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.transport_id in ^ids and row.lifecycle_state == "active" and
          fragment(
            "? < (SELECT v.version FROM unnest(?::text[], ?::integer[]) AS v(id, version) WHERE v.id = ?)",
            row.transport_version,
            ^ids,
            ^numbers,
            row.transport_id
          )
    )
  end

  defp routes_to_repin(transport) do
    from(row in RoutingRuleRow,
      where:
        row.organization_id == ^transport.organization_id and
          row.mission_id == ^transport.mission_id and
          row.transport_id == ^transport.transport_id and row.lifecycle_state == "active" and
          row.transport_version < ^transport.version
    )
  end

  @doc "Materialized legs of the named extra routes, with archived legs for revival."
  def extra_route_rows(organization_id, mission_id, ids) do
    RoutingRuleRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> where([row], row.origin == "spacecraft")
    |> order_by([row], asc: row.spacecraft_id, asc: row.purpose_label, asc: row.direction)
    |> BulkLookup.by_id(:profile_rule_id, ids)
    |> Enum.map(&RoutingRuleRow.to_domain/1)
    |> Enum.group_by(& &1.profile_rule_id)
  end

  @doc "Effective profile choices of the named spacecraft."
  def profile_choices(organization_id, mission_id, ids) do
    RoutingRuleRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> where([row], row.origin == "profile" and row.lifecycle_state != "archived")
    |> select([row], {row.spacecraft_id, {row.transport_id, row.direction, row.role}})
    |> BulkLookup.by_id(:spacecraft_id, ids)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, choices} -> {id, MapSet.new(choices)} end)
  end

  @doc false
  def planned_change(nil, desired), do: {nil, desired, :created}

  def planned_change(current, desired) do
    fields = @route_fields ++ [:metadata]

    unless same_route?(current, desired, fields) do
      {:ok, next} = build_next_rule(current, route_attrs(desired, fields))
      {current, next, :updated}
    end
  end

  @doc false
  def planned_archive(current) do
    {:ok, archived} =
      build_next_rule(current, %{
        lifecycle_state: :archived,
        enabled?: false,
        metadata_patch: %{"archived_at" => DateTime.utc_now()}
      })

    {current, archived, :archived}
  end

  @spec list_routing_rules_for_spacecraft(binary(), binary(), binary()) :: [RoutingRule.t()]
  def list_routing_rules_for_spacecraft(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id == ^spacecraft_id and row.lifecycle_state != "archived"
    )
    |> order_by([row], asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
  end

  @doc """
  The enabled inbound (or bidirectional) rules that are not archived, by spacecraft id (only the
  spacecraft that have one are present), for the spacecraft in `only` or the whole mission: what
  feeds a spacecraft's telemetry. One statement, whatever the fleet.
  """
  @spec feeding_rules_by_spacecraft(binary(), binary(), [binary()] | :all) :: %{
          binary() => [RoutingRule.t()]
        }
  def feeding_rules_by_spacecraft(organization_id, mission_id, only \\ :all) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state != "archived" and row.enabled and
        row.direction in ["inbound", "bidirectional"]
    )
    |> then(&if(is_list(only), do: where(&1, [row], row.spacecraft_id in ^only), else: &1))
    |> order_by([row], asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
    |> Enum.group_by(& &1.spacecraft_id)
  end

  @doc """
  `list_routing_rules_for_spacecraft/3` for many spacecraft in one query (fleet-scale previews):
  `%{spacecraft_id => [rule]}`, each list in the same order, every id present.
  """
  @spec list_routing_rules_for_spacecrafts(binary(), binary(), [binary()]) :: %{
          binary() => [map()]
        }
  def list_routing_rules_for_spacecrafts(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    found =
      RoutingRuleRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^spacecraft_ids and row.lifecycle_state != "archived"
      )
      |> order_by([row], asc: row.purpose_label, asc: row.direction)
      |> Repo.all()
      |> Enum.map(&RoutingRuleRow.to_domain/1)
      |> Enum.group_by(& &1.spacecraft_id)

    Map.new(spacecraft_ids, &{&1, Map.get(found, &1, [])})
  end

  @doc """
  The primary uplink rules of `spacecraft_ids`: the active, enabled `:primary` rules that carry
  commands out (`:outbound` or `:bidirectional`), one query, as a list in
  `list_routing_rules_for_spacecrafts/3`'s order. A reader that wants only these (the uplink leg
  of a booking) does not read, and build, every other rule of every spacecraft.
  """
  @spec list_primary_uplink_rules_for_spacecrafts(binary(), binary(), [binary()]) :: [map()]
  def list_primary_uplink_rules_for_spacecrafts(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id in ^spacecraft_ids and row.lifecycle_state == "active" and
        row.enabled == true and row.role == "primary" and
        row.direction in ["outbound", "bidirectional"]
    )
    |> order_by([row], asc: row.purpose_label, asc: row.direction)
    |> Repo.all()
    |> Enum.map(&RoutingRuleRow.to_domain/1)
  end

  @doc "Readiness counts across the active fleet's materialized profile and extra route legs."
  def readiness_counts(organization_id, mission_id) do
    routes =
      from(r in RoutingRuleRow,
        where: r.organization_id == ^organization_id and r.mission_id == ^mission_id,
        where: r.lifecycle_state == "active" and r.origin in ["profile", "spacecraft"],
        group_by: r.spacecraft_id,
        select: %{
          spacecraft_id: r.spacecraft_id,
          enabled: filter(count(), r.enabled),
          # UplinkResolution treats all stations on one authored rule as a single choice.
          primary_uplinks:
            filter(
              count(coalesce(r.profile_rule_id, r.routing_rule_id), :distinct),
              r.enabled and r.role == "primary" and r.direction in ["outbound", "bidirectional"]
            ),
          downlinks: filter(count(), r.enabled and r.direction in ["inbound", "bidirectional"]),
          disabled: filter(count(), not r.enabled)
        }
      )

    organization_id
    |> Spacecraft.active_fleet_query(mission_id)
    |> join(:left, [s], r in subquery(routes), on: r.spacecraft_id == s.spacecraft_id)
    |> select([_s, r], %{
      routing_rule_count: fragment("COALESCE(SUM(?), 0)::bigint", r.enabled),
      without_routing: filter(count(), coalesce(r.enabled, 0) == 0),
      multiple_uplinks: filter(count(), r.primary_uplinks > 1),
      without_downlink: filter(count(), r.enabled > 0 and r.downlinks == 0),
      disabled_route: filter(count(), r.disabled > 0)
    })
    |> Repo.one!()
  end

  @doc "Active profile-route counts per rule for spacecraft on one profile version."
  @spec profile_route_counts(binary(), binary(), binary(), pos_integer()) :: %{
          binary() => non_neg_integer()
        }
  def profile_route_counts(organization_id, mission_id, spacecraft_type_id, version) do
    organization_id
    |> profile_routes_query(mission_id, spacecraft_type_id, version)
    |> group_by([row], row.profile_rule_id)
    |> select([row], {row.profile_rule_id, count(row.routing_rule_id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "The first `limit` route names of one profile rule, by name."
  @spec profile_route_samples(
          binary(),
          binary(),
          binary(),
          pos_integer(),
          binary(),
          pos_integer()
        ) ::
          [binary()]
  def profile_route_samples(
        organization_id,
        mission_id,
        spacecraft_type_id,
        version,
        rule_id,
        limit
      ) do
    organization_id
    |> profile_routes_query(mission_id, spacecraft_type_id, version)
    |> where([row], row.profile_rule_id == ^rule_id)
    |> order_by([row], asc: row.display_name)
    |> limit(^limit)
    |> select([row], row.display_name)
    |> Repo.all()
  end

  defp profile_routes_query(organization_id, mission_id, spacecraft_type_id, version) do
    RoutingRuleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.origin == "profile" and row.lifecycle_state == "active" and
        row.spacecraft_type_id == ^spacecraft_type_id and row.spacecraft_type_version == ^version
    )
  end

  @spec list_routing_rule_events(binary(), binary(), binary()) :: [RoutingRuleEvent.t()]
  def list_routing_rule_events(organization_id, mission_id, routing_rule_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(routing_rule_id) do
    RoutingRuleEventRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.routing_rule_id == ^routing_rule_id
    )
    |> order_by([row], asc: row.occurred_at, asc: row.routing_rule_event_id)
    |> Repo.all()
    |> Enum.map(&RoutingRuleEventRow.to_domain/1)
  end

  defp prepare_rule(%RoutingRule{} = rule) do
    with {:ok, %Spacecraft{} = _spacecraft} <-
           Spacecraft.fetch_spacecraft(
             rule.organization_id,
             rule.mission_id,
             rule.spacecraft_id
           ),
         {:ok, %Transport{} = transport} <-
           TransportStore.fetch_transport_version(
             rule.organization_id,
             rule.mission_id,
             rule.transport_id,
             rule.transport_version
           ),
         :ok <- validate_transport_active(transport) do
      {:ok, rule}
    end
  end

  defp validate_transport_active(%Transport{lifecycle_state: :active}), do: :ok
  defp validate_transport_active(%Transport{}), do: {:error, :routing_rule_transport_archived}

  defp materialize_runtime_compatibility(%RoutingRule{enabled?: false} = rule), do: {:ok, rule}

  defp materialize_runtime_compatibility(%RoutingRule{} = rule) do
    with {:ok, %Spacecraft{} = spacecraft} <-
           Spacecraft.fetch_spacecraft(
             rule.organization_id,
             rule.mission_id,
             rule.spacecraft_id
           ),
         {:ok, source_endpoint} <-
           SourceEndpoints.ensure_managed_source_endpoint(rule.organization_id, spacecraft),
         {:ok, %Transport{} = transport} <-
           TransportStore.fetch_transport_version(
             rule.organization_id,
             rule.mission_id,
             rule.transport_id,
             rule.transport_version
           ),
         {:ok, provider_profile} <- fetch_materialized_provider(rule, transport),
         context = %{spacecraft: spacecraft, transport: transport, provider: provider_profile},
         {:ok, materialized} <-
           materialize_for_directions(rule, source_endpoint.source_endpoint_id, context) do
      {:ok, merge_materialized_refs(rule, materialized)}
    end
  end

  defp fetch_materialized_provider(_rule, %Transport{materialized_provider_profile_id: nil}) do
    {:error, :routing_rule_transport_provider_not_materialized}
  end

  defp fetch_materialized_provider(rule, %Transport{materialized_provider_profile_id: provider_id}) do
    ProfileStore.fetch_provider_profile(rule.organization_id, rule.mission_id, provider_id)
  end

  defp materialize_for_directions(
         %RoutingRule{direction: :bidirectional} = rule,
         source_endpoint_ref,
         context
       ) do
    with {:ok, inbound} <- materialize_direction(rule, :inbound, source_endpoint_ref, context),
         {:ok, outbound} <- materialize_direction(rule, :outbound, source_endpoint_ref, context) do
      {:ok, [inbound, outbound]}
    end
  end

  defp materialize_for_directions(
         %RoutingRule{direction: direction} = rule,
         source_endpoint_ref,
         context
       ) do
    with {:ok, materialized} <-
           materialize_direction(rule, direction, source_endpoint_ref, context) do
      {:ok, [materialized]}
    end
  end

  defp materialize_direction(
         rule,
         direction,
         source_endpoint_ref,
         %{provider: provider} = context
       ) do
    path_direction = path_direction(direction)
    selection_role = selection_role(rule.role)

    provider_ref = %{
      "provider_profile_id" => provider.provider_profile_id,
      "version" => provider.version
    }

    with {:ok, transport_refs} <- transport_refs(rule, direction, context) do
      persist_direction(
        rule,
        source_endpoint_ref,
        path_direction,
        selection_role,
        [
          provider_ref
        ],
        transport_refs
      )
    end
  end

  # Outbound legs release commands through an uplink gateway for this spacecraft (#44).
  defp transport_refs(rule, :outbound, context) do
    with {:ok, ref} <-
           UplinkGateway.ensure(rule, context.spacecraft, context.transport, context.provider),
         do: {:ok, [ref]}
  end

  defp transport_refs(_rule, _direction, _context), do: {:ok, []}

  defp persist_direction(
         rule,
         source_endpoint_ref,
         path_direction,
         selection_role,
         provider_refs,
         transport_refs
       ) do
    template = path_template(rule, path_direction, selection_role, provider_refs, transport_refs)

    with {:ok, template} <- PathTemplateStore.persist(rule.organization_id, template),
         assignment = link_assignment(rule, source_endpoint_ref, template),
         {:ok, assignment} <- LinkAssignmentStore.persist(rule.organization_id, assignment) do
      {:ok, %{path_template: template, link_assignment: assignment}}
    end
  end

  @doc false
  def route_artifacts(rule, endpoint, provider, gateway) do
    provider_refs = [
      %{"provider_profile_id" => provider.provider_profile_id, "version" => provider.version}
    ]

    transport_refs = if gateway, do: [UplinkGateway.ref(gateway)], else: []

    template =
      path_template(
        rule,
        path_direction(rule.direction),
        selection_role(rule.role),
        provider_refs,
        transport_refs
      )

    %{path_template: template, link_assignment: link_assignment(rule, endpoint, template)}
  end

  defp path_template(rule, path_direction, selection_role, provider_refs, transport_refs) do
    PathTemplate.new(%{
      organization_id: rule.organization_id,
      mission_id: rule.mission_id,
      path_id: "#{rule.routing_rule_id}:#{path_direction}",
      direction: path_direction,
      selection_role: selection_role,
      provider_path_ref: rule.provider_path_ref,
      provider_profile_ids: Enum.map(provider_refs, & &1["provider_profile_id"]),
      provider_profile_refs: provider_refs,
      transport_profile_ids: Enum.map(transport_refs, & &1["transport_profile_id"]),
      transport_profile_refs: transport_refs,
      metadata: routing_metadata(rule, path_direction)
    })
  end

  defp link_assignment(rule, source_endpoint_ref, template) do
    LinkAssignment.new(%{
      organization_id: rule.organization_id,
      mission_id: rule.mission_id,
      spacecraft_id: rule.spacecraft_id,
      source_endpoint_ref: source_endpoint_ref,
      path_template_id: template.path_template_id,
      path_template_version: template.version,
      direction: template.direction,
      selection_role: template.selection_role,
      provider_path_ref: rule.provider_path_ref,
      provider_profile_refs: template.provider_profile_refs,
      metadata: routing_metadata(rule, template.direction)
    })
  end

  defp routing_metadata(rule, direction) do
    %{
      "display_name" => "#{rule.display_name} #{direction}",
      "materialized_from_routing_rule_id" => rule.routing_rule_id
    }
  end

  defp path_direction(:inbound), do: :downlink
  defp path_direction(:outbound), do: :uplink

  defp selection_role(:primary), do: :selected
  defp selection_role(:candidate), do: :candidate
  defp selection_role(:contributing), do: :contributing

  @doc false
  def merge_materialized_refs(%RoutingRule{} = rule, materialized) do
    assignment_ids = Enum.map(materialized, & &1.link_assignment.link_assignment_id)
    path_template_ids = Enum.map(materialized, & &1.path_template.path_template_id)

    %RoutingRule{
      rule
      | materialized_link_assignment_id: List.first(assignment_ids),
        metadata:
          rule.metadata
          |> Map.put("materialized_link_assignment_ids", assignment_ids)
          |> Map.put("materialized_path_template_ids", path_template_ids)
    }
  end

  defp append_event(%RoutingRule{} = rule, default_event_type, opts) do
    event = route_event(rule, Keyword.get(opts, :event_type, default_event_type), opts)

    case Repo.insert(RoutingRuleEventRow.changeset(event)) do
      {:ok, %RoutingRuleEventRow{} = row} -> {:ok, RoutingRuleEventRow.to_domain(row)}
      {:error, %Changeset{} = changeset} -> {:error, changeset}
    end
  end

  @doc false
  def route_event(%RoutingRule{} = rule, event_type, opts \\ []) do
    RoutingRuleEvent.new(%{
      organization_id: rule.organization_id,
      mission_id: rule.mission_id,
      routing_rule_id: rule.routing_rule_id,
      event_type: event_type,
      actor_id: Keyword.get(opts, :actor_id),
      payload: event_payload(rule, event_type)
    })
  end

  defp event_payload(rule, event_type) do
    %{
      "event_type" => Atom.to_string(event_type),
      "spacecraft_id" => rule.spacecraft_id,
      "transport_id" => rule.transport_id,
      "transport_version" => rule.transport_version,
      "direction" => Atom.to_string(rule.direction),
      "role" => Atom.to_string(rule.role),
      "enabled" => rule.enabled?
    }
  end

  # Every save materializes fresh path templates and link assignments; retire the previous
  # ones so they stop counting as live paths (they were left active before).
  defp retire_materialized(%RoutingRule{} = rule) do
    patch = %{"retired_by_routing_rule" => rule.routing_rule_id}

    rule.metadata
    |> Map.get("materialized_link_assignment_ids", [])
    |> Enum.each(&LinkAssignmentStore.delete(rule.organization_id, rule.mission_id, &1, patch))

    rule.metadata
    |> Map.get("materialized_path_template_ids", [])
    |> Enum.each(&PathTemplateStore.delete(rule.organization_id, rule.mission_id, &1, patch))

    :ok
  end

  defp update_rule_row(%RoutingRule{} = rule) do
    case Repo.get_by(RoutingRuleRow,
           organization_id: rule.organization_id,
           mission_id: rule.mission_id,
           routing_rule_id: rule.routing_rule_id
         ) do
      nil ->
        {:error, :routing_rule_not_found}

      %RoutingRuleRow{} ->
        {count, _rows} =
          RoutingRuleRow
          |> where(
            [row],
            row.organization_id == ^rule.organization_id and
              row.mission_id == ^rule.mission_id and
              row.routing_rule_id == ^rule.routing_rule_id
          )
          |> Repo.update_all(
            set: [
              spacecraft_id: rule.spacecraft_id,
              lifecycle_state: Atom.to_string(rule.lifecycle_state),
              display_name: rule.display_name,
              purpose_label: rule.purpose_label,
              direction: Atom.to_string(rule.direction),
              transport_id: rule.transport_id,
              transport_version: rule.transport_version,
              provider_path_ref: rule.provider_path_ref,
              role: Atom.to_string(rule.role),
              enabled: rule.enabled?,
              materialized_link_assignment_id: rule.materialized_link_assignment_id,
              origin: Atom.to_string(rule.origin),
              profile_rule_id: rule.profile_rule_id,
              spacecraft_type_id: rule.spacecraft_type_id,
              spacecraft_type_version: rule.spacecraft_type_version,
              ground_station_id: rule.ground_station_id,
              leg_direction: rule.leg_direction,
              metadata: %{"value" => rule.metadata},
              updated_at: DateTime.utc_now()
            ]
          )

        case count do
          1 -> {:ok, 1}
          _other -> {:error, :routing_rule_not_found}
        end
    end
  end

  defp build_next_rule(%RoutingRule{} = rule, attrs) do
    metadata =
      rule.metadata
      |> Map.merge(Map.get(attrs, :metadata, %{}))
      |> Map.merge(Map.get(attrs, :metadata_patch, %{}))

    {:ok,
     RoutingRule.new(%{
       routing_rule_id: rule.routing_rule_id,
       organization_id: rule.organization_id,
       mission_id: rule.mission_id,
       spacecraft_id: Map.get(attrs, :spacecraft_id, rule.spacecraft_id),
       lifecycle_state: Map.get(attrs, :lifecycle_state, rule.lifecycle_state),
       display_name: Map.get(attrs, :display_name, rule.display_name),
       purpose_label: Map.get(attrs, :purpose_label, rule.purpose_label),
       direction: Map.get(attrs, :direction, rule.direction),
       transport_id: Map.get(attrs, :transport_id, rule.transport_id),
       transport_version: Map.get(attrs, :transport_version, rule.transport_version),
       provider_path_ref: Map.get(attrs, :provider_path_ref, rule.provider_path_ref),
       role: Map.get(attrs, :role, rule.role),
       enabled?: Map.get(attrs, :enabled?, rule.enabled?),
       materialized_link_assignment_id: nil,
       origin: rule.origin,
       profile_rule_id: rule.profile_rule_id,
       spacecraft_type_id: Map.get(attrs, :spacecraft_type_id, rule.spacecraft_type_id),
       spacecraft_type_version:
         Map.get(attrs, :spacecraft_type_version, rule.spacecraft_type_version),
       ground_station_id: rule.ground_station_id,
       leg_direction: rule.leg_direction,
       metadata: Map.drop(metadata, @materialized_keys)
     })}
  end

  defp put_organization_scope(%RoutingRule{} = rule, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case rule.organization_id do
      nil ->
        {:ok, %RoutingRule{rule | organization_id: organization_id}}

      ^organization_id ->
        {:ok, rule}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          rule.mission_id}}
    end
  end
end
