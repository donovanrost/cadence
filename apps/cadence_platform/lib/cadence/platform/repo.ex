defmodule Cadence.Platform.Repo do
  @moduledoc """
  The one Ecto repo. Its telemetry prefix stays `[:cadence, :repo]` (set in `config/config.exs`;
  Ecto would derive it from the module name): repo tracing and the metric catalog attach to those
  event names.

  Tables live in one Postgres schema per product area (`platform`, `mission_runtime`, `models`,
  `fleet`, `data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`,
  `commanding`, `workspace`), each area's schema modules carry `@schema_prefix`, and the database
  has no `search_path` fallback: an unqualified table name fails. An area's baseline is in its own
  app (`apps/cadence_<area>/priv/repo/<area>/`), so a run of one app migrates that app's area and
  the areas of its dependencies; the root and the console edge migrate all of them.
  """

  use Ecto.Repo,
    otp_app: :cadence_platform,
    adapter: Ecto.Adapters.Postgres

  # The areas that own tables, in baseline order: an area's tables reference only its own and earlier
  # areas' (the few later-pointing keys are added by the later area's baseline), and the baseline
  # versions sort the same way. Attention has no tables.
  @areas [
    platform: :cadence_platform,
    mission_runtime: :cadence_mission_runtime,
    models: :cadence_models,
    fleet: :cadence_fleet,
    data_connections: :cadence_data_connections,
    ground_network: :cadence_ground_network,
    contacts: :cadence_contacts,
    contact_planning: :cadence_contact_planning,
    telemetry: :cadence_telemetry,
    commanding: :cadence_commanding,
    workspace: :cadence_workspace
  ]

  @doc """
  The migration directories of every area app that is part of this run, in baseline order:
  `priv/repo/<area>/migrations` of each area's app. An app that is not a dependency of the running
  project is not on the code path and contributes nothing, so a test database holds an area and the
  areas below it (ADR-026 section 7). Migration versions sort across all of them.
  """
  @spec migration_paths() :: [Path.t()]
  def migration_paths do
    for {area, app} <- @areas,
        priv = :code.priv_dir(app),
        is_list(priv),
        path = Path.join([to_string(priv), "repo", Atom.to_string(area), "migrations"]),
        File.dir?(path),
        do: path
  end

  @doc """
  Runs every pending migration of every area (the release and `mix cadence.db.migrate` entry).
  """
  @spec migrate() :: :ok
  def migrate do
    {:ok, _, _} =
      Ecto.Migrator.with_repo(__MODULE__, fn repo ->
        Ecto.Migrator.run(repo, migration_paths(), :up, all: true)
      end)

    :ok
  end
end
