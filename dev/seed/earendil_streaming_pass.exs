Mix.install([:req, :jason])
Code.require_file("rest_client.exs", __DIR__)
Code.require_file("earendil_alarm_fixture.exs", __DIR__)

defmodule EarendilStreamingPass do
  @moduledoc """
  Books a telemetry pass that is still running when this script prints (QA-12501) and writes the
  craft and the pass's end to the file named by its first argument as JSON. The crawl's
  `CRAWL_IN_CONTACT=1` mode (`frontend/apps/console/e2e/crawl/run.sh`) runs it before preparing, so
  the strict `ops.spacecraft` crawl reads a craft in contact: its row, history and intervals are
  pushed to by `telemetry` and `limits` all the while. Over the public REST routes as the admin,
  against the stack the environment names (`BASE_URL`, `CADENCE_ADMIN_*`, `var/stack/seed.ids`).
  """

  import EarendilRestClient, only: [sign_in: 3]

  def run([out]) do
    base = System.get_env("BASE_URL") || "http://127.0.0.1:#{System.get_env("PORT", "4001")}"
    email = System.fetch_env!("CADENCE_ADMIN_EMAIL")
    password = System.fetch_env!("CADENCE_ADMIN_PASSWORD")
    count = String.to_integer(System.get_env("EARENDIL_SPACECRAFT_COUNT", "500"))
    ids = Path.expand("../../var/stack/seed.ids", __DIR__) |> File.read!() |> String.split("\n")
    mission_id = Enum.at(ids, 1)

    command_craft =
      "spacecraft-earendil-#{count |> Integer.to_string() |> String.pad_leading(3, "0")}"

    {client, _session} = sign_in(base, email, password)
    {_client, pass} = EarendilAlarmFixture.stream(client, mission_id, count, command_craft)
    File.mkdir_p!(Path.dirname(out))
    File.write!(out, Jason.encode!(pass))
    IO.puts("[crawl] craft in contact: #{pass.spacecraft_id}, pass ends #{pass.ends_at}")
  end
end

EarendilStreamingPass.run(System.argv())
