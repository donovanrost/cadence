ExUnit.start(exclude: [:questdb, :scale])
Logger.configure(level: Application.get_env(:logger, :level, :warning))

Ecto.Adapters.SQL.Sandbox.mode(Cadence.Platform.Repo, :manual)
