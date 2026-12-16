defmodule Mix.Tasks.Cadence.Db.Migrate do
  @moduledoc """
  Runs the pending migrations of every area app on the code path
  (`Cadence.Platform.Repo.migration_paths/0`), in baseline order. `mix ecto.migrate` alone would run
  only `priv/repo/migrations`, which no area uses.

  ## Usage

      mix cadence.db.migrate [--quiet] [--step N] [--to VERSION]

  Options are passed to `ecto.migrate`.
  """

  use Mix.Task

  alias Cadence.Platform.Repo

  @shortdoc "Run the migrations of every area"

  @impl true
  def run(args) do
    Mix.Task.run("app.config")

    paths = Enum.flat_map(Repo.migration_paths(), &["--migrations-path", &1])
    Mix.Task.reenable("ecto.migrate")
    Mix.Task.run("ecto.migrate", ["-r", inspect(Repo)] ++ paths ++ args)
  end
end
