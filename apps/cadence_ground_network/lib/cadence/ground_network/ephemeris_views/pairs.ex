defmodule Cadence.GroundNetwork.EphemerisViews.Pairs do
  @moduledoc """
  The provider ephemeris pairs: which spacecraft each mission provider should hold an orbit for,
  and where each pair stands. One statement joins the routing rules, transports, mission providers,
  source endpoints, element sets and the stored outcomes, so it is a read of the area's
  `EphemerisViews`, which may read any table of the area; the source endpoints come from the fleet
  directory's view (ADR-026 section 4). `Cadence.GroundNetwork.Ephemeris` reaches it through
  the documented port `Cadence.GroundNetwork.Ephemeris.Contracts.Pairs` (config `:ephemeris_pairs`).

  Implements `Cadence.GroundNetwork.Ephemeris.Contracts.Pairs`.
  """

  @behaviour Cadence.GroundNetwork.Ephemeris.Contracts.Pairs

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Repo

  # The managed endpoint id is this prefix and the spacecraft id (`Ids.managed_source_endpoint_id/1`).
  @managed_endpoint_prefix Ids.managed_source_endpoint_id("")

  # The pairs a run would act on, as `ProviderScheduling` resolves them: each spacecraft's
  # active, enabled downlink routing rules bind it, through a provider-managed transport, to the
  # mission provider VERSION that transport pins (the highest when two transports pin different
  # versions); the provider-side spacecraft ref is the source_ref of the spacecraft's managed
  # source endpoint, the one its routes deliver to and scheduling reads (#1191; no ref, no route,
  # no pair); and the current element set is the
  # newest epoch. The ref and the set are each one LIMIT 1 index probe per bound pair, so the
  # work scales with bound pairs, never with element-set history. The orbit source is the pinned
  # version's declared one; NULL (undeclared) behaves as lookup. A stored outcome (`uploaded`,
  # `failed`, `not_ready`, `lookup`, `norad_id_missing`) decides the bucket only while its basis
  # still holds: the same current set, the same bound (pinned) version and the same ref. The run
  # knows readiness, so its outcome wins over this query's view of the orbit source (a lower
  # ready version may differ from the highest pinned one, #974). Without a matching outcome every
  # pair is `pending`, whatever its orbit source: the run decides (upload, lookup,
  # norad_id_missing or not_ready), so a new set, a new ref or a newly pinned version is acted on
  # now instead of waiting out an old backoff or re-check, and a lookup pair is pending only until
  # its first run records an outcome.
  # `scope`: `:all` missions, `:mission` (`$1`/`$2`), or `:spacecraft` (`$1`/`$2` and the ids in
  # `$3`).
  @doc "The bound-pairs CTE (`pairs`) for the ephemeris findings, scoped `:mission` ($1, $2)."
  def pairs_sql(:mission), do: bound_sql(:mission)

  defp bound_sql(scope) do
    mission = fn alias ->
      case scope do
        :all ->
          "TRUE"

        :mission ->
          "#{alias}.organization_id = $1 AND #{alias}.mission_id = $2"

        :spacecraft ->
          "#{alias}.organization_id = $1 AND #{alias}.mission_id = $2 AND " <>
            "#{alias}.spacecraft_id = ANY($3::text[])"
      end
    end

    """
    WITH bound AS (
      SELECT DISTINCT ON (r.organization_id, r.mission_id, r.spacecraft_id, t.mission_provider_id)
        r.organization_id, r.mission_id, r.spacecraft_id,
        t.mission_provider_id AS provider_id, t.mission_provider_version AS provider_version
      FROM ground_network.comms_routing_rules r
      JOIN ground_network.comms_transports t
        ON t.organization_id = r.organization_id AND t.mission_id = r.mission_id
       AND t.transport_id = r.transport_id AND t.version = r.transport_version
      WHERE #{mission.("r")} AND r.lifecycle_state = 'active' AND r.enabled
        AND r.direction IN ('inbound', 'bidirectional') AND t.origin = 'provider_managed'
      ORDER BY r.organization_id, r.mission_id, r.spacecraft_id, t.mission_provider_id,
        t.mission_provider_version DESC
    ),
    pairs AS (
      SELECT b.organization_id, b.mission_id, b.provider_id, b.spacecraft_id,
        b.provider_version, ref.source_ref AS provider_spacecraft_ref,
        c.element_set_id, s.reason AS state_reason, s.next_retry_at AS state_next_retry_at,
        s.attempts AS state_attempts, s.updated_at AS state_updated_at,
        s.outcome_since AS state_outcome_since,
        CASE
          WHEN s.status IS NOT NULL AND s.element_set_id = c.element_set_id
           AND s.bound_provider_version = b.provider_version
           AND s.provider_spacecraft_ref = ref.source_ref THEN s.status
          ELSE 'pending'
        END AS bucket
      FROM bound b
      JOIN ground_network.mission_providers p
        ON p.organization_id = b.organization_id AND p.mission_id = b.mission_id
       AND p.provider_id = b.provider_id AND p.version = b.provider_version
       AND p.lifecycle_state <> 'archived'
       -- Archiving adds a newer, archived version while the pinned one stays active: such a
       -- provider is gone for the providers read and the member endpoint, so it is bound to
       -- nothing here either (#972).
       AND NOT EXISTS (
         SELECT 1 FROM ground_network.mission_providers a
         WHERE a.organization_id = b.organization_id AND a.mission_id = b.mission_id
           AND a.provider_id = b.provider_id AND a.lifecycle_state = 'archived'
           AND a.version > b.provider_version
       )
      CROSS JOIN LATERAL (
        SELECT se.source_ref
        FROM fleet.fleet_source_endpoint_directory se
        WHERE se.mission_id = b.mission_id AND se.organization_id = b.organization_id
          AND se.id = '#{@managed_endpoint_prefix}' || b.spacecraft_id
          AND btrim(se.source_ref) <> ''
        LIMIT 1
      ) ref
      CROSS JOIN LATERAL (
        SELECT e.element_set_id, e.norad_id
        FROM ground_network.orbit_element_sets e
        WHERE e.mission_id = b.mission_id AND e.spacecraft_id = b.spacecraft_id
          AND e.organization_id = b.organization_id
        ORDER BY e.epoch DESC, e.element_set_id DESC
        LIMIT 1
      ) c
      LEFT JOIN ground_network.provider_ephemeris_states s
        ON s.mission_id = b.mission_id AND s.provider_id = b.provider_id
       AND s.spacecraft_id = b.spacecraft_id
    )
    """
  end

  @doc """
  Per provider, its bound spacecraft that have a current element set, by bucket (one grouped
  query): `%{provider_id => %{"uploaded" | "failed" | "not_ready" | "pending" | "lookup" |
  "norad_id_missing" => n}}`. A spacecraft without a current element set is in no bucket. A
  recorded outcome counts while its set, pinned version and ref still hold: `uploaded`, `failed`,
  `not_ready` (bound, but no route to the provider is ready), `lookup`, `norad_id_missing`.
  Otherwise an upload provider's spacecraft is `pending` (never tried, a newer set, or a changed
  ref or pinned version not yet sent), and any other provider's is `lookup` or
  `norad_id_missing` by whether the current set carries a NORAD id.
  """
  @impl true
  @spec buckets(binary(), binary()) :: %{optional(binary()) => %{optional(binary()) => integer()}}
  def buckets(organization_id, mission_id) do
    sql = bound_sql(:mission) <> "SELECT provider_id, bucket, count(*) FROM pairs GROUP BY 1, 2"

    sql
    |> Repo.query!([organization_id, mission_id])
    |> Map.fetch!(:rows)
    |> Enum.reduce(%{}, fn [provider_id, bucket, n], acc ->
      Map.update(acc, provider_id, %{bucket => n}, &Map.put(&1, bucket, n))
    end)
  end

  @doc """
  Pending upload pairs across every mission, at most `limit` PAIRS (one query): the provider
  doesn't hold the current element set for its pinned version and current ref, and the pair
  isn't `failed` (the retry sweep owns those). Answers `{organization_id, mission_id,
  spacecraft_id, provider_id}`.
  """
  @impl true
  @spec pending(pos_integer()) :: [{binary(), binary(), binary(), binary()}]
  def pending(limit) do
    sql =
      bound_sql(:all) <>
        """
        SELECT organization_id, mission_id, spacecraft_id, provider_id
        FROM pairs WHERE bucket = 'pending' LIMIT $1
        """

    sql
    |> Repo.query!([limit])
    |> Map.fetch!(:rows)
    |> Enum.map(&List.to_tuple/1)
  end

  @doc """
  The bound pairs of these spacecraft that have a current element set, as the reconcile reads
  them (one query): `%{{provider_id, spacecraft_id} => %{provider_version, provider_spacecraft_ref,
  element_set_id}}`, where `provider_version` is the highest version the routing rules pin. The
  run records a pair it finds bound but without a ready route against exactly this basis.
  """
  @impl true
  @spec bound_pairs(binary(), binary(), [binary()]) :: %{optional({binary(), binary()}) => map()}
  def bound_pairs(_organization_id, _mission_id, []), do: %{}

  def bound_pairs(organization_id, mission_id, spacecraft_ids) do
    sql =
      bound_sql(:spacecraft) <>
        """
        SELECT pairs.provider_id, pairs.spacecraft_id, pairs.provider_version,
          pairs.provider_spacecraft_ref, pairs.element_set_id,
          ARRAY(
            SELECT r.routing_rule_id
            FROM ground_network.comms_routing_rules r
            JOIN ground_network.comms_transports t
              ON t.organization_id = r.organization_id AND t.mission_id = r.mission_id
             AND t.transport_id = r.transport_id AND t.version = r.transport_version
            WHERE r.organization_id = pairs.organization_id AND r.mission_id = pairs.mission_id
              AND r.spacecraft_id = pairs.spacecraft_id
              AND t.mission_provider_id = pairs.provider_id
              AND r.lifecycle_state = 'active' AND r.enabled
              AND r.direction IN ('inbound', 'bidirectional') AND t.origin = 'provider_managed'
          ) AS rule_ids
        FROM pairs
        """

    sql
    |> Repo.query!([organization_id, mission_id, spacecraft_ids])
    |> Map.fetch!(:rows)
    |> Map.new(fn [provider_id, spacecraft_id, version, ref, set, rule_ids] ->
      {{provider_id, spacecraft_id},
       %{
         provider_version: version,
         provider_spacecraft_ref: ref,
         element_set_id: set,
         rule_ids: rule_ids
       }}
    end)
  end
end
