import Config

# #50: test values that change between runs (the partition, the OS pid) are runtime config, so the
# compile-time config stays stable and switching MIX_TEST_PARTITION doesn't recompile everything.
# Every project's runtime.exs imports this file in the :test environment (S0 design 2.4), because
# each project reads only its own runtime config.
#
# One database per app stack (S0 design 7.1): a lower app's tests run on a database that has none
# of the schemas above it. `platform` is the Platform app's own, `data` the Data app's (Platform and
# Data schemas), `management` the Management app's (Platform and Management schemas), `control` the
# Control app's (Platform, Management, Data and Control schemas), `reads` the Reads app's (every
# layer's schema); `full` is every project that runs the whole node (the root, web, simulator).
partition = System.get_env("MIX_TEST_PARTITION", "")
app = Mix.Project.config()[:app]

stack =
  case app do
    :cadence_platform -> "platform"
    :cadence_data -> "data"
    :cadence_management -> "management"
    :cadence_control -> "control"
    :cadence_reads -> "reads"
    _other -> "full"
  end

suffix = if partition == "", do: "", else: "_#{partition}"

config :cadence_platform, Cadence.Platform.Repo, database: "cadence_test_#{stack}#{suffix}"

# The ingress journal is Data's: only the projects that run Data get a path.
if app not in [:cadence_platform, :cadence_management] do
  config :cadence_data, :ingress_journal,
    base_path:
      Path.join(
        System.tmp_dir!(),
        "cadence-ingress-journal-test-#{System.pid()}-#{System.get_env("MIX_TEST_PARTITION", "0")}"
      )
end
