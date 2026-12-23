defmodule Cadence.Fleet.SpacecraftAssignments do
  @moduledoc """
  Stores a spacecraft's saved configuration as assignments to shared, immutable artifacts.

  Each spacecraft's head points to its latest saved assignment. Assignments preserve the version,
  author, and exact endpoint. The artifact holds the shared inputs without the endpoint, so two
  spacecraft can use the same artifact. Reads join the assignment and artifact to resolve the
  full document.
  """

  import Ecto.Query

  alias Cadence.Boundary.ContentBasis
  alias Cadence.Boundary.Ids
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftAssignments.ArtifactRow
  alias Cadence.Fleet.SpacecraftAssignments.AssignmentRow
  alias Cadence.Fleet.SpacecraftAssignments.HeadRow
  alias Cadence.Platform.ContentHash
  alias Cadence.Platform.Repo

  @artifacts ArtifactRow
  @heads HeadRow
  @scope [:organization_id, :mission_id, :spacecraft_id]
  # Bound the number of PostgreSQL parameters per INSERT while keeping ordinary fleets in one batch.
  @batch_size 4_000

  @doc "Whether any spacecraft in this mission has a saved configuration."
  @spec saved?(binary(), binary()) :: boolean()
  def saved?(org, mission) do
    Repo.exists?(heads(org, mission))
  end

  @doc "Resolves the requested spacecraft heads, keyed by spacecraft ID."
  @spec latest_many(binary(), binary(), [binary()]) :: %{binary() => AssignmentRow.t()}
  def latest_many(_org, _mission, []), do: %{}

  def latest_many(org, mission, ids) do
    org
    |> headed_assignments(mission)
    |> where([head], head.spacecraft_id in ^ids)
    |> resolved()
    |> Map.new(&{&1.spacecraft_id, &1})
  end

  @doc "Resolves every spacecraft head in a mission."
  @spec list_latest(binary(), binary()) :: [AssignmentRow.t()]
  def list_latest(org, mission), do: org |> headed_assignments(mission) |> resolved()

  @doc "Returns the mission's spacecraft IDs and their head assignment IDs."
  @spec latest_for_mission(binary(), binary()) :: [
          %{spacecraft_id: binary(), configuration_revision_id: binary()}
        ]
  def latest_for_mission(org, mission) do
    org |> heads(mission) |> head_references() |> Repo.all()
  end

  @doc "Returns the requested spacecraft's head assignment IDs without resolving documents."
  @spec latest_references(binary(), binary(), [binary()]) :: %{binary() => binary()}
  def latest_references(org, mission, ids) do
    org
    |> heads(mission)
    |> where([head], head.spacecraft_id in ^ids)
    |> head_references()
    |> Repo.all()
    |> Map.new(&{&1.spacecraft_id, &1.configuration_revision_id})
  end

  @doc "Returns the mission's spacecraft heads that name a catalog revision."
  @spec catalog_usage_entries(binary(), binary()) :: [
          %{spacecraft_id: binary(), catalog_revision_id: binary()}
        ]
  def catalog_usage_entries(org, mission) do
    org
    |> headed_assignments(mission)
    |> with_artifact()
    |> where([artifact: artifact], not is_nil(artifact.catalog_revision_id))
    |> select([assignment: row, artifact: artifact], %{
      spacecraft_id: row.spacecraft_id,
      catalog_revision_id: artifact.catalog_revision_id
    })
    |> Repo.all()
  end

  @doc """
  The spacecraft whose saved configuration turns telemetry on, names a catalog, and has no managed
  source endpoint (its downlink has nowhere to land), sorted by id: one anti-join over the heads
  and the endpoints, answering with the exceptions only.
  """
  @spec telemetry_without_managed_endpoint(binary(), binary()) :: [binary()]
  def telemetry_without_managed_endpoint(org, mission) do
    prefix = Ids.managed_source_endpoint_id("")

    endpoints =
      from(endpoint in "mission_source_endpoints",
        prefix: "fleet",
        where: endpoint.mission_id == ^mission,
        select: %{source_endpoint_id: endpoint.source_endpoint_id}
      )

    org
    |> headed_assignments(mission)
    |> with_artifact()
    |> join(:left, [assignment: row], endpoint in subquery(endpoints),
      on: endpoint.source_endpoint_id == fragment("? || ?", ^prefix, row.spacecraft_id)
    )
    |> where(
      [artifact: artifact],
      not is_nil(artifact.catalog_revision_id) and
        fragment("? -> 'telemetry_enabled' = 'true'::jsonb", artifact.document)
    )
    |> where([..., endpoint], is_nil(endpoint.source_endpoint_id))
    |> order_by([assignment: row], row.spacecraft_id)
    |> select([assignment: row], row.spacecraft_id)
    |> Repo.all()
  end

  @doc """
  The spacecraft whose saved configuration names another catalog than the one they run on
  (`CatalogAuthority.mismatches/2`), found in one statement over the heads, the pinned profile
  versions and the overrides: the effective catalog is the override's value when the spacecraft
  has one for `catalog_revision_id`, else its pinned profile version's. A spacecraft without a
  pinned profile version, or whose effective catalog is unset, is not a mismatch.
  """
  @spec catalog_mismatches(binary(), binary()) :: [
          %{
            spacecraft_id: binary(),
            effective_catalog_revision_id: binary(),
            configured_catalog_revision_id: binary()
          }
        ]
  def catalog_mismatches(org, mission) do
    configured =
      org
      |> headed_assignments(mission)
      |> with_artifact()
      |> where([artifact: artifact], not is_nil(artifact.catalog_revision_id))
      |> select([assignment: row, artifact: artifact], %{
        spacecraft_id: row.spacecraft_id,
        catalog_revision_id: artifact.catalog_revision_id
      })

    own =
      from(override in "spacecraft_config_overrides",
        prefix: "fleet",
        where:
          override.organization_id == ^org and override.mission_id == ^mission and
            override.path == "catalog_revision_id",
        select: %{
          spacecraft_id: override.spacecraft_id,
          catalog_revision_id: fragment("?#>>'{value}'", override.value)
        }
      )

    from(craft in "mission_spacecraft",
      prefix: "fleet",
      join: head in subquery(configured),
      on: head.spacecraft_id == craft.spacecraft_id,
      join: profile in "mission_spacecraft_types",
      prefix: "fleet",
      on:
        profile.organization_id == craft.organization_id and
          profile.mission_id == craft.mission_id and
          profile.spacecraft_type_id == craft.spacecraft_type_id and
          profile.version == craft.spacecraft_type_version,
      left_join: o in subquery(own),
      on: o.spacecraft_id == craft.spacecraft_id,
      where: craft.organization_id == ^org and craft.mission_id == ^mission,
      where:
        fragment(
          "CASE WHEN ? IS NULL THEN ? ELSE ? END IS DISTINCT FROM ?",
          o.spacecraft_id,
          profile.catalog_revision_id,
          o.catalog_revision_id,
          head.catalog_revision_id
        ),
      where:
        fragment(
          "CASE WHEN ? IS NULL THEN ? ELSE ? END IS NOT NULL",
          o.spacecraft_id,
          profile.catalog_revision_id,
          o.catalog_revision_id
        ),
      order_by: craft.spacecraft_id,
      select: %{
        spacecraft_id: craft.spacecraft_id,
        effective_catalog_revision_id:
          fragment(
            "CASE WHEN ? IS NULL THEN ? ELSE ? END",
            o.spacecraft_id,
            profile.catalog_revision_id,
            o.catalog_revision_id
          ),
        configured_catalog_revision_id: head.catalog_revision_id
      }
    )
    |> Repo.all()
  end

  @doc """
  How many spacecraft heads name each catalog revision (`catalog_revision_id => count`), counted in
  one grouped statement.
  """
  @spec catalog_usage_counts(binary(), binary()) :: %{binary() => pos_integer()}
  def catalog_usage_counts(org, mission) do
    org
    |> headed_assignments(mission)
    |> with_artifact()
    |> where([artifact: artifact], not is_nil(artifact.catalog_revision_id))
    |> group_by([artifact: artifact], artifact.catalog_revision_id)
    |> select([artifact: artifact], {artifact.catalog_revision_id, count()})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The catalog rollout's buckets for one target revision (catalog C3, `Fleet.CatalogRollout`): the
  mission's active spacecraft pinned to a profile, grouped by profile and pinned version, each
  counted once, in one statement over the fleet, its saved heads and the overrides that set
  `catalog_revision_id`:
  `override_pinned` (an override sets its own catalog), else `already_on_revision` (its head names
  `target`), and `count` in all; the rest are movable.
  """
  @spec catalog_rollout_counts(binary(), binary(), binary()) :: [
          %{
            spacecraft_type_id: binary(),
            spacecraft_type_version: pos_integer() | nil,
            count: non_neg_integer(),
            override_pinned: non_neg_integer(),
            already_on_revision: non_neg_integer()
          }
        ]
  def catalog_rollout_counts(org, mission, target) do
    heads =
      org
      |> headed_assignments(mission)
      |> with_artifact()
      |> select([assignment: row, artifact: artifact], %{
        spacecraft_id: row.spacecraft_id,
        catalog_revision_id: artifact.catalog_revision_id
      })

    own =
      from(override in "spacecraft_config_overrides",
        prefix: "fleet",
        where:
          override.organization_id == ^org and override.mission_id == ^mission and
            override.path == "catalog_revision_id",
        select: %{spacecraft_id: override.spacecraft_id}
      )

    org
    |> Spacecraft.active_fleet_query(mission)
    |> where([craft], not is_nil(craft.spacecraft_type_id))
    |> join(:left, [craft], head in subquery(heads),
      on: head.spacecraft_id == craft.spacecraft_id
    )
    |> join(:left, [craft], o in subquery(own), on: o.spacecraft_id == craft.spacecraft_id)
    |> group_by([craft], [craft.spacecraft_type_id, craft.spacecraft_type_version])
    |> select([craft, head, o], %{
      spacecraft_type_id: craft.spacecraft_type_id,
      spacecraft_type_version: craft.spacecraft_type_version,
      count: count(craft.spacecraft_id),
      override_pinned: filter(count(craft.spacecraft_id), not is_nil(o.spacecraft_id)),
      already_on_revision:
        filter(
          count(craft.spacecraft_id),
          is_nil(o.spacecraft_id) and head.catalog_revision_id == ^target
        )
    })
    |> Repo.all()
  end

  @doc "Spacecraft whose current assignment names this catalog revision."
  @spec saved_on_catalog(binary(), binary(), binary()) :: [binary()]
  def saved_on_catalog(org, mission, catalog) do
    org
    |> headed_assignments(mission)
    |> with_artifact()
    |> where([artifact: artifact], artifact.catalog_revision_id == ^catalog)
    |> select([assignment: row], row.spacecraft_id)
    |> Repo.all()
  end

  @doc "Current assignment version for each requested spacecraft with an assignment."
  @spec latest_versions(binary(), binary(), [binary()]) :: %{binary() => pos_integer()}
  def latest_versions(_org, _mission, []), do: %{}

  def latest_versions(org, mission, ids) do
    org
    |> headed_assignments(mission)
    |> where([head], head.spacecraft_id in ^ids)
    |> select([assignment: row], {row.spacecraft_id, row.version})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Resolves exact assignments by ID, including historical assignments."
  @spec fetch_many(binary(), binary(), [binary()]) :: %{binary() => AssignmentRow.t()}
  def fetch_many(_org, _mission, []), do: %{}

  def fetch_many(org, mission, ids) do
    org
    |> scoped(mission)
    |> where([assignment: row], row.configuration_revision_id in ^ids)
    |> resolved()
    |> Map.new(&{&1.configuration_revision_id, &1})
  end

  @doc "`%{configuration_revision_id => {spacecraft_id, version}}` for the revisions that exist in this mission."
  @spec versions_of_revisions(binary(), binary(), [binary()]) :: %{
          binary() => {binary(), pos_integer()}
        }
  def versions_of_revisions(_org, _mission, []), do: %{}

  def versions_of_revisions(org, mission, revision_ids) do
    AssignmentRow
    |> where(
      [row],
      row.organization_id == ^org and row.mission_id == ^mission and
        row.configuration_revision_id in ^revision_ids
    )
    |> select([row], {row.configuration_revision_id, {row.spacecraft_id, row.version}})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  `{spacecraft_id, version, created_by}` for every saved version of the spacecraft with a version
  above `after_version` and up to `through_version`, in one statement. Callers narrow each
  spacecraft's own window.
  """
  @spec saved_by(binary(), binary(), [binary()], non_neg_integer(), pos_integer()) ::
          [{binary(), pos_integer(), binary()}]
  def saved_by(org, mission, spacecraft_ids, after_version, through_version) do
    AssignmentRow
    |> where(
      [row],
      row.organization_id == ^org and row.mission_id == ^mission and
        row.spacecraft_id in ^spacecraft_ids and row.version > ^after_version and
        row.version <= ^through_version
    )
    |> select([row], {row.spacecraft_id, row.version, row.created_by})
    |> Repo.all()
  end

  @doc "Returns up to 20 resolved assignments, newest version first."
  @spec history(binary(), binary(), binary()) :: [AssignmentRow.t()]
  def history(org, mission, spacecraft) do
    org
    |> scoped(mission)
    |> where([assignment: row], row.spacecraft_id == ^spacecraft)
    |> order_by([assignment: row], desc: row.version)
    |> limit(20)
    |> resolved()
  end

  @doc "Prepares an assignment from the resolved document and the change that produced it."
  @spec new(
          %{organization_id: binary(), mission_id: binary()},
          binary(),
          pos_integer(),
          map(),
          binary(),
          map()
        ) :: AssignmentRow.t()
  def new(mission, spacecraft, version, document, actor, evidence) do
    %AssignmentRow{
      organization_id: mission.organization_id,
      mission_id: mission.mission_id,
      spacecraft_id: spacecraft,
      configuration_revision_id: Ids.new("spacecraft_configuration"),
      version: version,
      catalog_revision_id: document["catalog_revision_id"],
      composition_id: evidence[:composition_id],
      effective_revision_id: evidence[:effective_revision_id],
      change_set_id: evidence[:change_set_id],
      change_set_revision: evidence[:change_set_revision],
      document: document,
      content_sha256: ContentHash.term_sha256(document),
      created_by: actor,
      inserted_at: DateTime.utc_now()
    }
  end

  @doc "Appends assignments and advances their heads under the caller's mission lock and transaction."
  @spec append([AssignmentRow.t()]) :: [AssignmentRow.t()]
  def append([]), do: []

  def append(rows) do
    pairs = Enum.map(rows, &encode/1)

    pairs
    |> Enum.map(&elem(&1, 1))
    |> Enum.uniq_by(&{&1.organization_id, &1.mission_id, &1.sha256})
    |> insert_batches(@artifacts,
      on_conflict: :nothing,
      conflict_target: [:organization_id, :mission_id, :sha256]
    )

    assignments = Enum.map(pairs, &elem(&1, 0))

    assignments
    |> Enum.map(&Map.take(&1, AssignmentRow.__schema__(:fields)))
    |> insert_batches(AssignmentRow, [])

    assignments
    |> Enum.map(&Map.take(&1, [:configuration_revision_id | @scope]))
    |> insert_batches(@heads,
      on_conflict: {:replace, [:configuration_revision_id]},
      conflict_target: @scope
    )

    assignments
  end

  defp encode(row) do
    document = row.document

    sha =
      ContentBasis.digest("spacecraft_configuration", 1,
        document: document,
        composition_id: row.composition_id,
        effective_revision_id: row.effective_revision_id
      )

    {%{row | artifact_sha256: sha},
     %{
       organization_id: row.organization_id,
       mission_id: row.mission_id,
       sha256: sha,
       document: document,
       catalog_revision_id: row.catalog_revision_id,
       composition_id: row.composition_id,
       effective_revision_id: row.effective_revision_id
     }}
  end

  defp insert_batches(rows, table, opts) do
    rows
    |> Enum.chunk_every(@batch_size)
    |> Enum.each(&Repo.insert_all(table, &1, opts))
  end

  defp scoped(org, mission) do
    from(row in AssignmentRow,
      as: :assignment,
      where: row.organization_id == ^org and row.mission_id == ^mission
    )
  end

  defp heads(org, mission) do
    from(head in @heads, where: head.organization_id == ^org and head.mission_id == ^mission)
  end

  defp head_references(query) do
    select(query, [head], map(head, [:spacecraft_id, :configuration_revision_id]))
  end

  defp headed_assignments(org, mission) do
    from(head in heads(org, mission),
      join: row in AssignmentRow,
      as: :assignment,
      on:
        row.configuration_revision_id == head.configuration_revision_id and
          row.organization_id == head.organization_id and row.mission_id == head.mission_id and
          row.spacecraft_id == head.spacecraft_id
    )
  end

  defp with_artifact(query) do
    from([assignment: row] in query,
      join: artifact in @artifacts,
      as: :artifact,
      on:
        artifact.sha256 == row.artifact_sha256 and
          artifact.organization_id == row.organization_id and
          artifact.mission_id == row.mission_id
    )
  end

  defp resolved(query) do
    query
    |> with_artifact()
    |> select([assignment: row, artifact: artifact], {
      row,
      artifact.document,
      artifact.catalog_revision_id,
      artifact.composition_id,
      artifact.effective_revision_id
    })
    |> Repo.all()
    |> Enum.map(fn {row, document, catalog, composition, revision} ->
      %{
        row
        | document: document,
          content_sha256: ContentHash.term_sha256(document),
          catalog_revision_id: catalog,
          composition_id: composition,
          effective_revision_id: revision
      }
    end)
  end
end
