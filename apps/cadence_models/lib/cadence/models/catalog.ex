defmodule Cadence.Models.Catalog do
  @moduledoc """
  Shared catalog artifact and import-run infrastructure for telemetry and command
  catalog import.
  """

  import Ecto.Query

  alias Cadence.Boundary.Modules
  alias Ecto.Changeset

  alias Cadence.Capability.Dispatch.TelemetryBinding

  alias Cadence.Catalog.{ImportResult, Registry, Source}

  alias Cadence.Models.Catalog.{
    Actor,
    ArtifactRow,
    CompositionPins,
    Database,
    DatabaseRow,
    Events,
    ImportExecution,
    ImportRunRow,
    ModelImporters,
    ModelRevisions,
    RevisionRow
  }

  alias Cadence.Models.Catalog.Contracts.{Artifact, Facts, ImportRun, Revision}

  alias Cadence.Models.Catalog.Contracts.OperationalEvents, as: CatalogEvents
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Missions
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event, as: OperationalEvent

  alias Cadence.Platform.Repo

  @doc """
  The binding rule id a packet observation of `spacecraft_id` carries, decoded by `producer_id`
  under mission model revision `revision_id` (see `Cadence.Capability.Dispatch.TelemetryBinding`).
  Telemetry storage rebuilds stored observations' binding ids with it (DECISIONS #103).
  """
  @spec binding_rule_id(binary(), binary(), binary()) :: binary()
  defdelegate binding_rule_id(revision_id, spacecraft_id, producer_id), to: TelemetryBinding

  @spec list_importers(keyword()) :: [%{module: module(), descriptor: map()}]
  def list_importers(opts \\ []) when is_list(opts) do
    Registry.list_importers(opts)
  end

  @spec create_database(binary(), binary(), map()) :: {:ok, Database.t()} | {:error, term()}
  def create_database(organization_id, mission_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and is_map(attrs) do
    database =
      attrs
      |> Map.put(:organization_id, organization_id)
      |> Map.put(:mission_id, mission_id)
      |> Database.new()

    with {:ok, _mission} <- Missions.fetch_mission(organization_id, mission_id),
         {:ok, %DatabaseRow{} = row} <-
           Repo.insert(DatabaseRow.changeset(database)) do
      {:ok, DatabaseRow.to_domain(row)}
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch_database(binary(), binary(), binary()) :: {:ok, Database.t()} | {:error, term()}
  def fetch_database(organization_id, mission_id, catalog_database_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(catalog_database_id) do
    case Repo.get_by(
           DatabaseRow,
           organization_id: organization_id,
           mission_id: mission_id,
           catalog_database_id: catalog_database_id
         ) do
      nil -> {:error, :catalog_database_not_found}
      %DatabaseRow{} = row -> {:ok, DatabaseRow.to_domain(row)}
    end
  end

  @spec list_databases(binary(), binary(), keyword()) :: [Database.t()]
  def list_databases(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    catalog_family = Keyword.get(opts, :catalog_family)

    DatabaseRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_catalog_family(catalog_family)
    |> order_by([row], asc: row.name, asc: row.catalog_database_id)
    |> Repo.all()
    |> Enum.map(&DatabaseRow.to_domain/1)
  end

  @spec persist_artifact(binary(), Artifact.t()) :: {:ok, Artifact.t()} | {:error, term()}
  def persist_artifact(organization_id, %Artifact{} = artifact) when is_binary(organization_id) do
    with {:ok, scoped_artifact} <- put_organization_scope(artifact, organization_id),
         {:ok, _mission} <- Missions.fetch_mission(organization_id, scoped_artifact.mission_id),
         :ok <-
           ensure_database_scope(
             organization_id,
             scoped_artifact.mission_id,
             scoped_artifact.catalog_database_id
           ),
         {:ok, _row} <-
           Repo.insert(ArtifactRow.changeset(scoped_artifact),
             on_conflict: :nothing,
             conflict_target: [:artifact_id]
           ) do
      {:ok, scoped_artifact}
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch_artifact(binary(), binary(), binary()) :: {:ok, Artifact.t()} | {:error, term()}
  def fetch_artifact(organization_id, mission_id, artifact_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(artifact_id) do
    case Repo.get_by(
           ArtifactRow,
           organization_id: organization_id,
           mission_id: mission_id,
           artifact_id: artifact_id
         ) do
      nil -> {:error, :catalog_artifact_not_found}
      %ArtifactRow{} = row -> {:ok, ArtifactRow.to_domain(row)}
    end
  end

  @spec list_artifacts(binary(), binary(), keyword()) :: [Artifact.t()]
  def list_artifacts(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    catalog_family = Keyword.get(opts, :catalog_family)
    catalog_database_id = Keyword.get(opts, :catalog_database_id)
    artifact_ids = Keyword.get(opts, :artifact_ids)

    ArtifactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_catalog_family(catalog_family)
    |> maybe_filter_catalog_database_id(catalog_database_id)
    |> maybe_filter_artifact_ids(artifact_ids)
    |> order_by([row], desc: row.uploaded_at, desc: row.artifact_id)
    |> Repo.all()
    |> Enum.map(&ArtifactRow.to_domain/1)
  end

  @doc """
  What a list shows of source files: `%{artifact_id => %{name, format_key}}`. Selects those two
  columns; the uploaded file itself is never read.
  """
  @spec artifact_labels(binary(), binary(), [binary()]) :: %{
          binary() => %{name: binary(), format_key: binary()}
        }
  def artifact_labels(_organization_id, _mission_id, []), do: %{}

  def artifact_labels(organization_id, mission_id, artifact_ids) do
    from(row in ArtifactRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.artifact_id in ^artifact_ids,
      select: {row.artifact_id, %{name: row.artifact_name, format_key: row.format_key}}
    )
    |> Repo.all()
    |> Map.new()
  end

  @spec start_import_run(binary(), binary(), binary(), binary(), keyword()) ::
          {:ok, ImportRun.t()} | {:error, term()}
  def start_import_run(organization_id, mission_id, artifact_id, importer_key, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(artifact_id) and
             is_binary(importer_key) and is_list(opts) do
    # An import names who ran it (lead 11-17): a revision's importer is what the model gate reads.
    with :ok <- Actor.recorded(Keyword.get(opts, :requested_by)),
         {:ok, %Artifact{} = artifact} <- fetch_artifact(organization_id, mission_id, artifact_id),
         {:ok, %{module: importer_module, descriptor: descriptor}} <-
           Registry.fetch_importer(
             importer_key,
             Keyword.get(opts, :importer_version, :latest),
             opts
           ),
         :ok <- ensure_catalog_family_match(artifact.catalog_family, descriptor.catalog_family),
         catalog_database_id <-
           Keyword.get(opts, :catalog_database_id, artifact.catalog_database_id),
         :ok <- ensure_database_scope(organization_id, mission_id, catalog_database_id),
         :ok <- validate_artifact(importer_module, artifact),
         run <-
           build_run(
             %Artifact{artifact | catalog_database_id: catalog_database_id},
             descriptor,
             opts
           ),
         {:ok, %ImportRun{} = persisted_run} <- insert_run(run) do
      case Jobs.enqueue(
             :catalog_import_run,
             mission_id,
             persisted_run.import_run_id,
             %{"import_run_id" => persisted_run.import_run_id}
           ) do
        {:ok, _job} ->
          {:ok, persisted_run}

        {:error, reason} ->
          failed_run =
            %ImportRun{
              persisted_run
              | status: :failed,
                failure_reason: {:job_enqueue_failed, reason},
                completed_at: DateTime.utc_now()
            }

          _ = update_run(failed_run)
          {:error, reason}
      end
    end
  end

  @doc """
  Whether a run of this job type is safe to run again after the node stopped mid-run (Jobs
  recovery, 11-14): yes, since the revision fix (domain reviewed). The importer re-parses the
  artifact content already stored; the mission-model writes are content-addressed and
  on_conflict :nothing; a revision import finds the revision this run already made (looked up
  again under the catalog_databases lock) and only republishes its cache-invalidation fact.
  """
  @spec rerun_safe?(atom()) :: boolean()
  def rerun_safe?(:catalog_import_run), do: true
  def rerun_safe?(_job_type), do: false

  @doc false
  @spec execute_enqueued_run(binary(), keyword()) :: {:ok, ImportRun.t()} | {:error, term()}
  def execute_enqueued_run(import_run_id, opts \\ [])
      when is_binary(import_run_id) and is_list(opts) do
    with {:ok, %ImportRun{} = run} <- fetch_import_run_by_id(import_run_id),
         {:ok, %Artifact{} = artifact} <-
           fetch_artifact(run.organization_id, run.mission_id, run.artifact_id),
         {:ok, %{module: importer_module, descriptor: descriptor}} <-
           Registry.fetch_importer(run.importer_key, run.importer_version, opts),
         :ok <- ensure_catalog_family_match(artifact.catalog_family, descriptor.catalog_family),
         :ok <- validate_artifact(importer_module, artifact) do
      execute_run(run, artifact, importer_module, Keyword.get(opts, :event_bus, EventBus))
    end
  end

  @spec fetch_import_run(binary(), binary(), binary()) :: {:ok, ImportRun.t()} | {:error, term()}
  def fetch_import_run(organization_id, mission_id, import_run_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(import_run_id) do
    case Repo.get_by(
           ImportRunRow,
           organization_id: organization_id,
           mission_id: mission_id,
           import_run_id: import_run_id
         ) do
      nil -> {:error, :catalog_import_run_not_found}
      %ImportRunRow{} = row -> {:ok, ImportRunRow.to_domain(row)}
    end
  end

  @spec list_import_runs(binary(), binary(), keyword()) :: [ImportRun.t()]
  def list_import_runs(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    artifact_id = Keyword.get(opts, :artifact_id)
    catalog_database_id = Keyword.get(opts, :catalog_database_id)
    status = Keyword.get(opts, :status)

    ImportRunRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_catalog_database_id(catalog_database_id)
    |> maybe_filter_artifact_id(artifact_id)
    |> maybe_filter_status(status)
    |> order_by([row], desc: row.started_at, desc: row.import_run_id)
    |> Repo.all()
    |> Enum.map(&ImportRunRow.to_domain/1)
  end

  @spec latest_import_run_by_artifact(binary(), binary()) ::
          %{optional(binary()) => ImportRun.t()}
  def latest_import_run_by_artifact(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    ImportRunRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> order_by([row], desc: row.started_at, desc: row.import_run_id)
    |> Repo.all()
    |> Enum.map(&ImportRunRow.to_domain/1)
    |> Enum.reduce(%{}, fn %ImportRun{artifact_id: artifact_id} = run, acc ->
      Map.put_new(acc, artifact_id, run)
    end)
  end

  @doc "Who imported a mission-model revision; see `Cadence.Models.Catalog.ModelImporters`."
  @spec model_importers(binary(), binary(), binary()) :: [binary()]
  defdelegate model_importers(organization_id, mission_id, mission_model_revision_id),
    to: ModelImporters,
    as: :list

  @doc "The first person who imported each mission-model revision, in two statements."
  @spec first_model_importers(binary(), binary(), [binary()]) :: %{binary() => binary()}
  defdelegate first_model_importers(organization_id, mission_id, mission_model_revision_ids),
    to: ModelImporters,
    as: :first_users

  @doc "Every actor who imported a mission-model revision, services included (#280)."
  @spec model_import_actors(binary(), binary(), binary()) :: [
          {:user, binary()} | {:service, binary()}
        ]
  defdelegate model_import_actors(organization_id, mission_id, mission_model_revision_id),
    to: ModelImporters,
    as: :actors

  @doc "The separation actor a stored actor document counts as (`ModelImporters.actor_of/1`)."
  @spec model_import_actor_of(map() | nil) :: {:user, binary()} | {:service, binary()} | nil
  defdelegate model_import_actor_of(created_by), to: ModelImporters, as: :actor_of

  @doc "The stored importer documents `model_import_actors/3` counts (D2, #543)."
  defdelegate model_import_documents(organization_id, mission_id, mission_model_revision_id),
    to: ModelImporters,
    as: :documents

  @doc "Which of the mission-model revisions a catalog revision names; see `ModelRevisionNaming`."
  @spec catalog_named_model_revisions(binary(), binary(), [binary()]) :: MapSet.t()
  defdelegate catalog_named_model_revisions(
                organization_id,
                mission_id,
                mission_model_revision_ids
              ),
              to: Cadence.Models.Catalog.ModelRevisionNaming,
              as: :named

  @doc "`:ok` when a catalog revision names the mission-model revision; see `ModelRevisionNaming`."
  defdelegate require_named_model_revision(
                organization_id,
                mission_id,
                mission_model_revision_id
              ),
              to: Cadence.Models.Catalog.ModelRevisionNaming,
              as: :require_named

  @doc """
  The mission-model revision produced by the catalog revision just before the one that produced
  `mission_model_revision_id` in the same catalog database, or nil (a first import). The default
  baseline a model approval compares against (#92 a).
  """
  @spec previous_model_revision(binary(), binary(), binary()) :: binary() | nil
  def previous_model_revision(organization_id, mission_id, mission_model_revision_id) do
    scoped =
      where(
        RevisionRow,
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id
      )

    with %{catalog_database_id: database, revision_number: number} <-
           scoped
           |> where([row], row.mission_model_revision_id == ^mission_model_revision_id)
           |> order_by([row], asc: row.revision_number)
           |> limit(1)
           |> Repo.one() do
      scoped
      # A catalog revision that didn't change the model (nil or this same revision) isn't a
      # baseline: comparing against itself reads as 'nothing changed' (api-ops).
      |> where(
        [row],
        row.catalog_database_id == ^database and row.revision_number < ^number and
          not is_nil(row.mission_model_revision_id) and
          row.mission_model_revision_id != ^mission_model_revision_id
      )
      |> order_by([row], desc: row.revision_number)
      |> limit(1)
      |> select([row], row.mission_model_revision_id)
      |> Repo.one()
    end
  end

  @doc """
  The catalog revision that introduced each of `revision_ids` (`%{model_revision_id => catalog
  revision}`; absent: none recorded), for the console's "catalog rev N" naming.
  """
  @spec catalogs_of_model_revisions(binary(), binary(), [binary()]) :: %{
          binary() => ModelRevisions.catalog_revision()
        }
  def catalogs_of_model_revisions(organization_id, mission_id, revision_ids),
    do: ModelRevisions.for_models(organization_id, mission_id, revision_ids)

  @doc "`catalogs_of_model_revisions/3` over several missions at once."
  @spec catalogs_of_model_revisions_in(binary(), [binary()], [binary()]) :: %{
          binary() => ModelRevisions.catalog_revision()
        }
  def catalogs_of_model_revisions_in(organization_id, mission_ids, revision_ids),
    do: ModelRevisions.for_models_in(organization_id, mission_ids, revision_ids)

  @doc "The first catalog revision that recorded `mission_model_revision_id`, or nil."
  @spec first_catalog_revision_of_model(binary(), binary(), binary()) :: Revision.t() | nil
  def first_catalog_revision_of_model(organization_id, mission_id, mission_model_revision_id),
    do: ModelRevisions.first_for_model(organization_id, mission_id, mission_model_revision_id)

  @doc "The catalog revision's one-layer composition at '/', when it exists in the tenant."
  @spec composition_of_catalog_revision(binary(), binary(), binary()) ::
          {:ok, binary()} | {:error, :none}
  def composition_of_catalog_revision(organization_id, mission_id, catalog_revision_id),
    do: CompositionPins.for_catalog_revision(organization_id, mission_id, catalog_revision_id)

  @doc "The catalog revision a one-layer composition was imported from, or nil."
  @spec catalog_revision_of_composition(binary(), binary(), binary()) :: binary() | nil
  def catalog_revision_of_composition(organization_id, mission_id, composition_id),
    do: CompositionPins.catalog_revision_for(organization_id, mission_id, composition_id)

  @doc "The per-mission number of a catalog revision, or nil."
  @spec catalog_revision_number(binary(), binary(), binary() | nil) :: integer() | nil
  def catalog_revision_number(organization_id, mission_id, catalog_revision_id),
    do: CompositionPins.catalog_number(organization_id, mission_id, catalog_revision_id)

  @spec fetch_revision(binary(), binary(), binary()) :: {:ok, Revision.t()} | {:error, term()}
  def fetch_revision(organization_id, mission_id, catalog_revision_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(catalog_revision_id) do
    case Repo.get_by(
           RevisionRow,
           organization_id: organization_id,
           mission_id: mission_id,
           catalog_revision_id: catalog_revision_id
         ) do
      nil -> {:error, :catalog_revision_not_found}
      %RevisionRow{} = row -> {:ok, RevisionRow.to_domain(row)}
    end
  end

  @spec fetch_revision_by_import_run(binary(), binary(), binary()) ::
          {:ok, Revision.t()} | {:error, term()}
  def fetch_revision_by_import_run(organization_id, mission_id, import_run_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(import_run_id) do
    case Repo.get_by(
           RevisionRow,
           organization_id: organization_id,
           mission_id: mission_id,
           import_run_id: import_run_id
         ) do
      nil -> {:error, :catalog_revision_not_found}
      %RevisionRow{} = row -> {:ok, RevisionRow.to_domain(row)}
    end
  end

  @spec list_revisions(binary(), binary(), binary() | nil, keyword()) :: [Revision.t()]
  def list_revisions(organization_id, mission_id, catalog_database_id \\ nil, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    RevisionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_filter_catalog_database_id(catalog_database_id)
    |> maybe_filter_artifact_id(Keyword.get(opts, :artifact_id))
    |> maybe_filter_import_run_id(Keyword.get(opts, :import_run_id))
    |> order_by([row], desc: row.revision_number, desc: row.inserted_at)
    |> Repo.all()
    |> Enum.map(&RevisionRow.to_domain/1)
  end

  @spec latest_revision(binary(), binary(), binary()) :: {:ok, Revision.t()} | {:error, term()}
  def latest_revision(organization_id, mission_id, catalog_database_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(catalog_database_id) do
    RevisionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.catalog_database_id == ^catalog_database_id
    )
    |> order_by([row], desc: row.revision_number, desc: row.inserted_at)
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> {:error, :catalog_revision_not_found}
      %RevisionRow{} = row -> {:ok, RevisionRow.to_domain(row)}
    end
  end

  @spec start_revision_import(binary(), binary(), binary(), Artifact.t(), binary(), keyword()) ::
          {:ok, ImportRun.t()} | {:error, term()}
  def start_revision_import(
        organization_id,
        mission_id,
        catalog_database_id,
        %Artifact{} = artifact,
        importer_key,
        opts \\ []
      )
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(catalog_database_id) and is_binary(importer_key) and is_list(opts) do
    with :ok <- Actor.recorded(Keyword.get(opts, :requested_by)),
         {:ok, %Database{} = database} <-
           fetch_database(organization_id, mission_id, catalog_database_id),
         artifact <- %Artifact{artifact | catalog_database_id: catalog_database_id},
         :ok <-
           ensure_database_family_compatible(database.catalog_family, artifact.catalog_family),
         {:ok, %Artifact{} = persisted_artifact} <- persist_artifact(organization_id, artifact) do
      start_import_run(
        organization_id,
        mission_id,
        persisted_artifact.artifact_id,
        importer_key,
        opts
        |> Keyword.put(:catalog_database_id, catalog_database_id)
        |> Keyword.update(:metadata, %{"create_revision" => true}, fn
          metadata when is_map(metadata) -> Map.put(metadata, "create_revision", true)
          _other -> %{"create_revision" => true}
        end)
      )
    end
  end

  defp build_run(%Artifact{} = artifact, descriptor, opts) do
    ImportRun.new(%{
      organization_id: artifact.organization_id,
      mission_id: artifact.mission_id,
      catalog_database_id: artifact.catalog_database_id,
      artifact_id: artifact.artifact_id,
      catalog_family: artifact.catalog_family,
      importer_key: descriptor.importer_key,
      importer_version: descriptor.version,
      requested_by: Keyword.get(opts, :requested_by, %{}),
      metadata: Keyword.get(opts, :metadata, %{})
    })
  end

  defp maybe_attach_created_revision(%ImportRun{} = run, event_bus) do
    if create_revision_run?(run) do
      case create_revision_from_completed_run(run, event_bus) do
        {:ok, %Revision{} = revision} ->
          %ImportRun{
            run
            | result_document:
                Map.put(run.result_document || %{}, "catalog_revision", %{
                  "catalog_revision_id" => revision.catalog_revision_id,
                  "catalog_database_id" => revision.catalog_database_id,
                  "revision_number" => revision.revision_number,
                  "revision_label" => revision.revision_label
                })
          }

        {:error, reason} ->
          %ImportRun{
            run
            | status: :failed,
              failure_reason: {:catalog_revision_creation_failed, reason}
          }
      end
    else
      run
    end
  end

  defp create_revision_run?(%ImportRun{catalog_database_id: nil}), do: false

  defp create_revision_run?(%ImportRun{metadata: metadata}) when is_map(metadata) do
    Map.get(metadata, "create_revision") == true or Map.get(metadata, :create_revision) == true
  end

  defp create_revision_run?(%ImportRun{}), do: false

  # Idempotent (director 11-14): a rerun of the same import run finds the revision it already
  # made instead of inserting a second (which the unique index on import_run_id refused, failing
  # a completed run). The revision and its operational event commit together; the fact is
  # published after the commit.
  defp create_revision_from_completed_run(%ImportRun{} = run, event_bus) do
    case fetch_revision_by_import_run(run.organization_id, run.mission_id, run.import_run_id) do
      # Published again (domain): a node that stopped between the commit and the publish lost
      # the fact; its one consumer is an idempotent dashboard cache invalidation.
      {:ok, %Revision{} = revision} ->
        Facts.publish(event_bus, revision)
        {:ok, revision}

      {:error, :catalog_revision_not_found} ->
        with {:ok, revision} <- insert_revision_from_completed_run(run) do
          Facts.publish(event_bus, revision)
          {:ok, revision}
        end
    end
  end

  defp insert_revision_from_completed_run(%ImportRun{} = run) do
    with {:ok, %Artifact{} = artifact} <-
           fetch_artifact(run.organization_id, run.mission_id, run.artifact_id),
         {:ok, %Database{} = database} <-
           fetch_database(run.organization_id, run.mission_id, run.catalog_database_id),
         mission_model_revision_id <-
           run.result_document
           |> metadata_value("mission_model")
           |> metadata_value("revision_id"),
         :ok <- ensure_revision_basis(mission_model_revision_id),
         attrs <-
           %{
             organization_id: run.organization_id,
             mission_id: run.mission_id,
             catalog_database_id: run.catalog_database_id,
             catalog_family: database.catalog_family,
             artifact_id: artifact.artifact_id,
             import_run_id: run.import_run_id,
             mission_model_layer_id:
               run.result_document
               |> metadata_value("mission_model")
               |> metadata_value("layer_ids")
               |> first_value(),
             mission_model_revision_id: mission_model_revision_id,
             content_sha256: artifact.content_sha256,
             created_by: run.requested_by,
             notes: metadata_value(run.metadata, "revision_notes"),
             metadata: %{
               "source_artifact_name" => artifact.artifact_name,
               "importer_key" => run.importer_key
             }
           },
         {:ok, revision} <- persist_revision(run, attrs) do
      {:ok, revision}
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  # The database row is locked while the next number and label are chosen (domain): two runs
  # on one database at once take turns instead of one failing on the unique
  # (catalog_database_id, revision_number) index.
  defp persist_revision(%ImportRun{} = run, attrs) do
    Repo.transaction(fn ->
      _locked = lock_database(run.catalog_database_id)

      # Under the lock, again (domain): two reruns of the same import run at once both miss the
      # check before the lock; the second must find the first's revision, not insert another.
      case fetch_revision_by_import_run(run.organization_id, run.mission_id, run.import_run_id) do
        {:ok, %Revision{} = existing} -> existing
        {:error, :catalog_revision_not_found} -> insert_locked_revision(run, attrs)
      end
    end)
  end

  defp insert_locked_revision(%ImportRun{} = run, attrs) do
    revision_number = next_revision_number(run.catalog_database_id)

    revision =
      attrs
      |> Map.merge(%{
        revision_number: revision_number,
        revision_label: revision_label(run, revision_number)
      })
      |> Revision.new()

    with {:ok, %RevisionRow{} = row} <- Repo.insert(RevisionRow.changeset(revision)),
         revision = RevisionRow.to_domain(row),
         {:ok, %OperationalEvent{}} <-
           revision
           |> CatalogEvents.from_catalog_revision(row.inserted_at)
           |> then(&OperationalEvents.persist_event(Repo, &1)) do
      revision
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp lock_database(catalog_database_id) do
    from(row in DatabaseRow,
      where: row.catalog_database_id == ^catalog_database_id,
      lock: "FOR UPDATE"
    )
    |> Repo.one()
  end

  defp ensure_revision_basis(revision_id) when is_binary(revision_id) and revision_id != "",
    do: :ok

  defp ensure_revision_basis(_revision_id), do: {:error, :catalog_revision_requires_model}

  defp next_revision_number(catalog_database_id) do
    query =
      from(row in RevisionRow,
        where: row.catalog_database_id == ^catalog_database_id,
        select: max(row.revision_number)
      )

    case Repo.one(query) do
      nil -> 1
      number -> number + 1
    end
  end

  defp revision_label(%ImportRun{} = run, revision_number) do
    run.metadata
    |> metadata_value("revision_label")
    |> case do
      nil -> "Revision #{revision_number}"
      "" -> "Revision #{revision_number}"
      label -> label
    end
  end

  defp metadata_value(metadata, key) when is_map(metadata) and is_binary(key) do
    Map.get(metadata, key) || Map.get(metadata, metadata_atom_key(key))
  end

  defp metadata_value(_metadata, _key), do: nil

  defp first_value([value | _rest]), do: value
  defp first_value(_other), do: nil

  defp metadata_atom_key("revision_label"), do: :revision_label
  defp metadata_atom_key("revision_notes"), do: :revision_notes
  defp metadata_atom_key(_key), do: nil

  defp execute_run(%ImportRun{} = run, %Artifact{} = artifact, importer_module, event_bus) do
    context = %{
      organization_id: run.organization_id,
      mission_id: run.mission_id,
      import_run_id: run.import_run_id
    }

    case importer_module.import(source_from_artifact(artifact), context) do
      {:ok, %ImportResult{} = import_result} ->
        case ImportExecution.persist(
               run.organization_id,
               run.import_run_id,
               import_result,
               run.requested_by || %{}
             ) do
          {:ok, outcome} ->
            completed_run =
              %ImportRun{
                run
                | status: :completed,
                  imported_definition_count: outcome.imported_definition_count,
                  diagnostics: outcome.diagnostics,
                  result_document: outcome.result_document,
                  failure_reason: nil,
                  completed_at: DateTime.utc_now()
              }

            completed_run
            |> maybe_attach_created_revision(event_bus)
            |> update_run()

          {:error, reason} ->
            fail_run(run, reason)
        end

      {:error, reason} ->
        fail_run(run, reason)
    end
  rescue
    exception ->
      failed_run =
        %ImportRun{
          run
          | status: :failed,
            failure_reason: {:exception, Exception.message(exception)},
            completed_at: DateTime.utc_now()
        }

      update_run(failed_run)
  catch
    kind, reason ->
      failed_run =
        %ImportRun{
          run
          | status: :failed,
            failure_reason: {kind, reason},
            completed_at: DateTime.utc_now()
        }

      update_run(failed_run)
  end

  defp fail_run(%ImportRun{} = run, reason) do
    failed_run = %ImportRun{
      run
      | status: :failed,
        failure_reason: reason,
        completed_at: DateTime.utc_now()
    }

    update_run(failed_run)
  end

  defp insert_run(%ImportRun{} = run) do
    case Repo.insert(ImportRunRow.changeset(run)) do
      {:ok, %ImportRunRow{} = row} ->
        domain_run = ImportRunRow.to_domain(row)
        Events.broadcast_started(domain_run)
        {:ok, domain_run}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp update_run(%ImportRun{} = run) do
    case Repo.get(ImportRunRow, run.import_run_id) do
      nil ->
        {:error, :catalog_import_run_not_found}

      %ImportRunRow{} = row ->
        case Repo.update(ImportRunRow.changeset(row, run)) do
          {:ok, %ImportRunRow{} = updated_row} ->
            domain_run = ImportRunRow.to_domain(updated_row)
            broadcast_for_status(domain_run)
            {:ok, domain_run}

          {:error, %Changeset{} = changeset} ->
            {:error, changeset}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp broadcast_for_status(%ImportRun{status: :completed} = run),
    do: Events.broadcast_completed(run)

  defp broadcast_for_status(%ImportRun{status: :failed} = run),
    do: Events.broadcast_failed(run)

  defp broadcast_for_status(%ImportRun{} = run),
    do: Events.broadcast_updated(run)

  defp fetch_import_run_by_id(import_run_id) do
    case Repo.get(ImportRunRow, import_run_id) do
      nil -> {:error, :catalog_import_run_not_found}
      %ImportRunRow{} = row -> {:ok, ImportRunRow.to_domain(row)}
    end
  end

  defp put_organization_scope(%Artifact{} = artifact, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case artifact.organization_id do
      nil ->
        {:ok, %Artifact{artifact | organization_id: organization_id}}

      ^organization_id ->
        {:ok, artifact}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          artifact.mission_id}}
    end
  end

  defp ensure_catalog_family_match(catalog_family, catalog_family), do: :ok

  defp ensure_catalog_family_match(artifact_catalog_family, importer_catalog_family) do
    {:error,
     {:catalog_importer_family_mismatch, artifact_catalog_family, importer_catalog_family}}
  end

  defp ensure_database_family_compatible(:combined, catalog_family)
       when catalog_family in [:telemetry, :command, :combined],
       do: :ok

  defp ensure_database_family_compatible(catalog_family, catalog_family), do: :ok

  defp ensure_database_family_compatible(database_catalog_family, artifact_catalog_family) do
    {:error,
     {:catalog_database_family_mismatch, database_catalog_family, artifact_catalog_family}}
  end

  defp ensure_database_scope(_organization_id, _mission_id, nil), do: :ok

  defp ensure_database_scope(organization_id, mission_id, catalog_database_id)
       when is_binary(catalog_database_id) do
    case fetch_database(organization_id, mission_id, catalog_database_id) do
      {:ok, %Database{}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_artifact(importer_module, %Artifact{} = artifact) do
    if Modules.exports?(importer_module, :validate, 1) do
      importer_module.validate(source_from_artifact(artifact))
    else
      :ok
    end
  end

  defp source_from_artifact(%Artifact{} = artifact) do
    Source.new(%{
      artifact_id: artifact.artifact_id,
      organization_id: artifact.organization_id,
      mission_id: artifact.mission_id,
      catalog_family: artifact.catalog_family,
      artifact_name: artifact.artifact_name,
      format_key: artifact.format_key,
      format_version: artifact.format_version,
      media_type: artifact.media_type,
      source_artifact: artifact.source_artifact,
      metadata: artifact.metadata
    })
  end

  defp maybe_filter_catalog_family(query, nil), do: query

  defp maybe_filter_catalog_family(query, catalog_family) do
    where(query, [row], row.catalog_family == ^Atom.to_string(catalog_family))
  end

  defp maybe_filter_catalog_database_id(query, nil), do: query

  defp maybe_filter_catalog_database_id(query, catalog_database_id),
    do: where(query, [row], row.catalog_database_id == ^catalog_database_id)

  defp maybe_filter_artifact_ids(query, nil), do: query

  defp maybe_filter_artifact_ids(query, artifact_ids) when is_list(artifact_ids),
    do: where(query, [row], row.artifact_id in ^artifact_ids)

  defp maybe_filter_artifact_id(query, nil), do: query

  defp maybe_filter_artifact_id(query, artifact_id),
    do: where(query, [row], row.artifact_id == ^artifact_id)

  defp maybe_filter_import_run_id(query, nil), do: query

  defp maybe_filter_import_run_id(query, import_run_id),
    do: where(query, [row], row.import_run_id == ^import_run_id)

  defp maybe_filter_status(query, nil), do: query

  defp maybe_filter_status(query, status),
    do: where(query, [row], row.status == ^Atom.to_string(status))
end
