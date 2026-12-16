defmodule Cadence.Platform.Repo do
  @moduledoc """
  The one Ecto repo. Its telemetry prefix stays `[:cadence, :repo]` (set in `config/config.exs`;
  Ecto would derive it from the module name): repo tracing and the metric catalog attach to those
  event names.

  Tables live in one Postgres schema per layer (`platform`, `management`, `data`, `control`,
  `reads`), each layer's modules carry `@schema_prefix`, and the database has no `search_path`
  fallback: an unqualified table name fails. A layer's migrations are its own directory, so one
  migration run takes all of `migration_paths/0`, lower layers first. All of them are in the
  Platform app until the DB node.
  """

  use Ecto.Repo,
    otp_app: :cadence_platform,
    adapter: Ecto.Adapters.Postgres

  # The layers' migration directories, lowest layer first (their versions sort the same way).
  @layers [:platform, :management, :data, :control, :reads]

  @doc """
  The migration directories of every layer, lowest layer first: `priv/repo/<layer>/migrations` of
  the Platform app. Until the DB node gives each area its own baseline (X0 design 5.8), the four
  plane baselines live here beside Platform's, so every app's database is the full one and an
  extracted app's test run needs no plane app. Migration versions sort across all of them.
  """
  @spec migration_paths() :: [Path.t()]
  def migration_paths do
    priv = to_string(:code.priv_dir(:cadence_platform))

    for layer <- @layers,
        path = Path.join([priv, "repo", Atom.to_string(layer), "migrations"]),
        File.dir?(path),
        do: path
  end

  @doc """
  Runs every pending migration of every layer (the release and `mix cadence.db.migrate` entry).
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
