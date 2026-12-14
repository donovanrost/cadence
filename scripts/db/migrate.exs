# Runs every migration under the given paths on the database named by VERIFY_DB, with no ecto task
# (so the database name is not the test partition's). Usage: mix run --no-start migrate.exs PATH...
Logger.configure(level: :warning)
db = System.fetch_env!("VERIFY_DB")
paths = System.argv()

config = Application.get_env(:cadence_platform, Cadence.Platform.Repo)

Application.put_env(
  :cadence_platform,
  Cadence.Platform.Repo,
  Keyword.merge(config, database: db, pool_size: 2, pool: DBConnection.ConnectionPool)
)

{:ok, _, _} =
  Ecto.Migrator.with_repo(Cadence.Platform.Repo, fn repo ->
    Ecto.Migrator.run(repo, paths, :up, all: true, log: false)
  end)
