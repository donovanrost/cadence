defmodule Cadence.Platform.Repo do
  @moduledoc """
  The one Ecto repo. Its telemetry prefix stays `[:cadence, :repo]` (set in `config/config.exs`;
  Ecto would derive it from the module name): repo tracing and the metric catalog attach to those
  event names.

  Tables live in one Postgres schema per layer (`platform`, `management`, `data`, `control`,
  `reads`), each layer's modules carry `@schema_prefix`, and the database has no `search_path`
  fallback: an unqualified table name fails. A layer's migrations are its own directory, so one
  migration run takes all of `migration_paths/0`, lower layers first.
  """

  use Ecto.Repo,
    otp_app: :cadence_platform,
    adapter: Ecto.Adapters.Postgres

  # Each layer's migrations are in its own app, `priv/repo/<layer>/migrations`. A layer that is not
  # in the build (a lower app's test run) has no directory and contributes none. The layers not yet
  # extracted still sit in the root app, `:cadence`; each extraction node names its own app here.
  @layer_apps [
    platform: :cadence_platform,
    management: :cadence_management,
    data: :cadence_data,
    control: :cadence_control,
    reads: :cadence_reads
  ]

  @doc """
  The migration directories of every layer in the running build, lowest layer first. Migration
  versions sort across all of them, so a layer's baseline always follows the layers below.
  """
  @spec migration_paths() :: [Path.t()]
  def migration_paths do
    for {layer, app} <- @layer_apps,
        priv = :code.priv_dir(app),
        is_list(priv),
        path = Path.join([to_string(priv), "repo", Atom.to_string(layer), "migrations"]),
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
