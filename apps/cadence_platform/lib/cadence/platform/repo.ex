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
    otp_app: :cadence,
    adapter: Ecto.Adapters.Postgres

  @layers ~w(platform management data control reads)

  @doc """
  The migration directories of every layer in the running build, lowest layer first. Migration
  versions sort across all of them, so a layer's baseline always follows the layers below.
  """
  @spec migration_paths() :: [Path.t()]
  def migration_paths do
    for layer <- @layers, do: Application.app_dir(:cadence, "priv/repo/#{layer}/migrations")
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
