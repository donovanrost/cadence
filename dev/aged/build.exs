# Builds the aged history into the running stack's databases (Postgres by COPY, QuestDB by the
# product's observation writer). Run from apps/cadence_web, MIX_ENV=dev, the stack's env:
#   mix run --no-start ../../dev/aged/build.exs
# Env: AGED_CONTEXT (context.json), AGED_OUT (var/aged/work), AGED_DAYS (profile default),
# AGED_PROFILE (profile.json). Phoenix should be stopped by the caller (dev/stack aged build does).
Code.require_file("postgres_stage.exs", __DIR__)
Code.require_file("observation_stage.exs", __DIR__)

defmodule Aged.Build do
  @moduledoc false
  alias Cadence.History.{Context, Profile, World}

  @load_order ~w(
    contacts.scheduled_contacts contacts.scheduled_contact_revisions contacts.provider_reservations contacts.realized_contacts
    contacts.contact_pass_results contacts.contact_actions
    commanding.command_groups commanding.command_requests commanding.command_queue_entries
    commanding.command_release_attempts commanding.command_verifier_instances
    commanding.command_approvals commanding.command_group_events
    telemetry.telemetry_limit_events telemetry.alarm_episodes telemetry.alarm_episode_events
    platform.operational_events contacts.provider_reservation_changes contacts.provider_change_approvals
    ground_network.provider_evidence ground_network.provider_event_inbox
  ) ++ [Cadence.History.PlanningRows.tables(), Cadence.History.ConfigRows.tables()]

  def run do
    root = Path.expand("../..", __DIR__)
    profile_path = System.get_env("AGED_PROFILE", Path.join(root, "dev/aged/profile.json"))
    profile = Profile.load!(profile_path)

    profile =
      if days = System.get_env("AGED_DAYS"),
        do: Profile.with_days(profile, String.to_integer(days)),
        else: profile

    out = System.get_env("AGED_OUT", Path.join(root, "var/aged/work"))
    db = System.fetch_env!("CADENCE_DEV_DATABASE")
    psql = ["-X", "-h", "localhost", "-d", db]

    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    anchor =
      NaiveDateTime.new!(Date.add(NaiveDateTime.to_date(now), -(profile.days - 1)), ~T[00:00:00])

    history_end = NaiveDateTime.add(now, -3600, :second)

    context_path = System.get_env("AGED_CONTEXT", Path.join(root, "var/aged/context.json"))
    ctx = Context.from_map(context_path |> File.read!() |> Jason.decode!(), anchor, history_end)

    IO.puts(
      "aged build: #{length(ctx.spacecraft)} spacecraft, #{profile.days} days, anchor #{anchor}, history ends #{history_end}, profile #{Profile.digest(profile)}"
    )

    File.rm_rf!(out)
    stage = Path.join(out, "stage")
    File.mkdir_p!(stage)
    {:ok, _} = Application.ensure_all_started(:req)

    started = System.monotonic_time(:millisecond)
    generated = generate(profile, ctx, stage, root)
    gen_ms = System.monotonic_time(:millisecond) - started
    IO.puts("generate + QuestDB write: #{gen_ms} ms")

    load_started = System.monotonic_time(:millisecond)
    counts = Aged.PostgresStage.load(stage, @load_order, psql)

    # the ledger's head moves to the last revision the build wrote (the product's `Ledger.record` does this)
    head = """
    UPDATE fleet.mission_config_heads h SET revision_number = r.revision_number, revision_id = r.revision_id
    FROM (SELECT DISTINCT ON (mission_id) mission_id, revision_number, revision_id FROM fleet.mission_config_revisions
          ORDER BY mission_id, revision_number DESC) r WHERE h.mission_id = r.mission_id
    """

    {_, 0} =
      System.cmd("psql", psql ++ ["-v", "ON_ERROR_STOP=1", "-c", head], stderr_to_stdout: true)

    {_, 0} = System.cmd("psql", psql ++ ["-c", "ANALYZE"], stderr_to_stdout: true)
    load_ms = System.monotonic_time(:millisecond) - load_started
    IO.puts("COPY + ANALYZE: #{load_ms} ms")

    manifest = %{
      "profile" => profile.raw["name"],
      "profile_digest" => Profile.digest(profile),
      "days" => profile.days,
      "spacecraft" => length(ctx.spacecraft),
      "anchor" => NaiveDateTime.to_iso8601(anchor),
      "history_end" => NaiveDateTime.to_iso8601(history_end),
      "built_at" => NaiveDateTime.to_iso8601(now),
      "generate_questdb_ms" => gen_ms,
      "copy_ms" => load_ms,
      "observations_written" => generated.observations,
      "postgres_rows" => counts
    }

    File.write!(Path.join(out, "build-manifest.json"), Jason.encode!(manifest, pretty: true))
    File.rm_rf!(stage)
    IO.puts("manifest: #{Path.join(out, "build-manifest.json")}")
  end

  defp generate(profile, ctx, stage, root) do
    budget_gib = Profile.get(profile, ["disk", "abort_free_gib"])
    qdb = Path.join(root, "var/questdb")

    counts =
      0..(profile.days - 1)
      |> Task.async_stream(
        fn day ->
          t = System.monotonic_time(:millisecond)
          world = World.day(profile, ctx, day)
          Aged.PostgresStage.write_day(stage, day, world.tables)
          n = Aged.ObservationStage.write_day(ctx, world.samples)
          rows = world.tables |> Map.values() |> Enum.map(&length/1) |> Enum.sum()

          IO.puts(
            "  day #{day}: #{rows} postgres rows, #{n} observations, #{System.monotonic_time(:millisecond) - t} ms"
          )

          check_disk(qdb, budget_gib, profile)
          n
        end,
        max_concurrency: String.to_integer(System.get_env("AGED_CONCURRENCY", "3")),
        timeout: :infinity,
        ordered: true
      )
      |> Enum.map(fn {:ok, n} -> n end)

    %{observations: Enum.sum(counts)}
  end

  defp check_disk(qdb, abort_free_gib, profile) do
    {df, 0} = System.cmd("df", ["-k", "/System/Volumes/Data"])

    free_gib =
      df
      |> String.split("\n", trim: true)
      |> List.last()
      |> String.split()
      |> Enum.at(3)
      |> String.to_integer()
      |> div(1_048_576)

    # QuestDB creates and removes partition directories while it writes: du may report a vanished one.
    {du, _status} = System.cmd("du", ["-sk", qdb], stderr_to_stdout: false)
    qdb_gb = du |> String.split() |> hd() |> String.to_integer() |> Kernel./(1_048_576)
    budget = Profile.get(profile, ["disk", "questdb_budget_gb"])

    if free_gib < abort_free_gib,
      do: raise("abort: #{free_gib} GiB free on the data volume, below #{abort_free_gib}")

    if qdb_gb > budget,
      do:
        raise("abort: QuestDB holds #{Float.round(qdb_gb, 1)} GB, above the #{budget} GB budget")
  end
end

Aged.Build.run()
