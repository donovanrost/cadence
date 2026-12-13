import Config

# #50: test values that change between runs (the partition, the OS pid) are runtime config, so the
# compile-time config stays stable and switching MIX_TEST_PARTITION doesn't recompile everything.
# Every project's runtime.exs imports this file in the :test environment (S0 design 2.4), because
# each project reads only its own runtime config.
#
# One database per app stack (S0 design 7.1): a lower app's tests run on a database that has none
# of the schemas above it. `platform` is the Platform app's own; `full` is every project that runs
# the layers still in the root app. Each extraction node adds its layer's stack here.
partition = System.get_env("MIX_TEST_PARTITION", "")
app = Mix.Project.config()[:app]
stack = if app == :cadence_platform, do: "platform", else: "full"
suffix = if partition == "", do: "", else: "_#{partition}"

config :cadence_platform, Cadence.Platform.Repo, database: "cadence_test_#{stack}#{suffix}"

# The ingress journal is Data's and still in the root app: only the projects that run it get a path.
if app != :cadence_platform do
  config :cadence, :ingress_journal,
    base_path:
      Path.join(
        System.tmp_dir!(),
        "cadence-ingress-journal-test-#{System.pid()}-#{System.get_env("MIX_TEST_PARTITION", "0")}"
      )
end
