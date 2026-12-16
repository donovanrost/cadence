# :questdb tests need a real QuestDB; CI's questdb-integration job runs them (--only questdb).
ExUnit.start(exclude: [:questdb, :scale])
Code.require_file("../../../test/support/content_basis_canary.exs", __DIR__)
Logger.configure(level: Application.get_env(:logger, :level, :warning))

# `mix test.planes` runs a few tests with the application down (`--no-start`, CADENCE_TEST_PLANE):
# they start the supervisors they need by hand.
case System.get_env("CADENCE_TEST_PLANE") do
  plane when plane in [nil, ""] ->
    Ecto.Adapters.SQL.Sandbox.mode(Cadence.Platform.Repo, :manual)

  _plane ->
    {:ok, _started_apps} = Application.ensure_all_started(:telemetry)
    {:ok, _started_apps} = Application.ensure_all_started(:opentelemetry)
end
