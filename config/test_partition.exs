import Config

# #50: test values that change between runs (the partition, the OS pid) are runtime config, so the
# compile-time config stays stable and switching MIX_TEST_PARTITION doesn't recompile everything.
# Every project's runtime.exs imports this file in the :test environment (S0 design 2.4), because
# each project reads only its own runtime config.
#
# One database per app (X0 design 5.8, DEC-X0-5): `cadence_test_<app>_<partition>`, named after the app
# without its `cadence_` prefix (`platform`, `data`, `management`, `control`, `reads`, and each area
# app as it is extracted); `full` for the apps that run the whole node (the root, web, simulator).
# Until the DB node every test database is the full one: the layers' baselines all live in the Platform
# app (`Repo.migration_paths/0`), so every schema exists whichever app runs.
partition = System.get_env("MIX_TEST_PARTITION", "")
app = Mix.Project.config()[:app]

stack =
  if app in [:cadence, :cadence_web, :cadence_simulator],
    do: "full",
    else: app |> Atom.to_string() |> String.replace_prefix("cadence_", "")

suffix = if partition == "", do: "", else: "_#{partition}"

config :cadence_platform, Cadence.Platform.Repo, database: "cadence_test_#{stack}#{suffix}"

# The ingress journal is the Mission runtime's: only the projects that run it get a path.
if app not in [
     :cadence_platform,
     :cadence_management,
     :cadence_attention,
     :cadence_models,
     :cadence_fleet,
     :cadence_data_connections,
     :cadence_ground_network,
     :cadence_contacts,
     :cadence_contact_planning
   ] do
  config :cadence_mission_runtime, :ingress_journal,
    base_path:
      Path.join(
        System.tmp_dir!(),
        "cadence-ingress-journal-test-#{System.pid()}-#{System.get_env("MIX_TEST_PARTITION", "0")}"
      )
end
