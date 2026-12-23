# Lets the product build its own read models from the loaded source rows: the mission event
# projection (the product's rebuild) and, through the running server, the organization audit.
# Run from apps/cadence_web: mix run --no-start ../../dev/aged/project.exs MISSION_ID
[mission_id] = System.argv()

# The rebuild writes one transaction of every event of 30 days; the pool's 15 s default deadline cuts it
# on a busy machine (CPB: DBConnection timeout at 28 s). This script is a build tool, not a request.
repo_config = Application.get_env(:cadence_platform, Cadence.Platform.Repo, [])

Application.put_env(
  :cadence_platform,
  Cadence.Platform.Repo,
  Keyword.put(repo_config, :timeout, :infinity)
)

{:ok, _} = Application.ensure_all_started(:cadence_workspace)
{:ok, count} = Cadence.Workspace.MissionEvents.Projection.rebuild(mission_id)
IO.puts("mission_events rebuilt: #{count}")
