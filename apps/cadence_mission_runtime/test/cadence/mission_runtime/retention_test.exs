defmodule Cadence.MissionRuntime.RetentionTest do
  use Cadence.UnitCase, async: false

  alias Cadence.MissionRuntime.Retention

  # A plug-in whose observation store keeps observations as long as the test says
  # (`Plugin.observation_days/0`): Telemetry's plug-in answers from its own configuration.
  defmodule ObservationStore do
    @moduledoc false
    @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

    @impl true
    def observation_days do
      :cadence_mission_runtime
      |> Application.get_env(:test_observation_store, [])
      |> Keyword.get(:retention_days)
    end
  end

  @keys [
    {:cadence_platform, :retention},
    {:cadence_mission_runtime, :test_observation_store},
    {:cadence_mission_runtime, :runtime_plugins},
    {:cadence_mission_runtime, :ingress_journal}
  ]

  setup do
    saved =
      for {app, key} <- @keys,
          do: {{app, key}, Application.get_env(app, key)}

    on_exit(fn ->
      for {{app, key}, value} <- saved do
        if value == nil,
          do: Application.delete_env(app, key),
          else: Application.put_env(app, key, value)
      end
    end)

    Application.put_env(:cadence_mission_runtime, :runtime_plugins, [ObservationStore])

    :ok
  end

  test "the archives follow the observation retention unless set" do
    Application.put_env(:cadence_mission_runtime, :test_observation_store, retention_days: 45)
    Application.delete_env(:cadence_platform, :retention)

    assert Retention.observation_days() == 45
    assert Retention.ingress_archive_days() == 45
    assert Retention.protocol_archive_days() == 45

    Application.put_env(:cadence_platform, :retention, ingress_archive_days: 10)
    assert Retention.ingress_archive_days() == 10
    assert Retention.protocol_archive_days() == 45
  end

  test "the replay horizon is the longest window a stream can be replayed from, plus the margin" do
    Application.put_env(:cadence_mission_runtime, :test_observation_store, retention_days: 30)

    Application.put_env(:cadence_mission_runtime, :ingress_journal,
      completed_stream_retention_ms: 72 * 3_600_000
    )

    Application.put_env(:cadence_platform, :retention, stream_key_margin_days: 7)

    # 30 (archives) vs 3 (journal): the archives, + 7.
    assert Retention.replay_horizon_days() == 37

    Application.put_env(:cadence_platform, :retention,
      ingress_archive_days: 60,
      stream_key_margin_days: 7
    )

    assert Retention.replay_horizon_days() == 67

    Application.put_env(:cadence_platform, :retention,
      protocol_archive_days: 90,
      stream_key_margin_days: 2
    )

    assert Retention.replay_horizon_days() == 92

    # The journal can be the longest.
    Application.put_env(:cadence_platform, :retention,
      ingress_archive_days: 1,
      protocol_archive_days: 1,
      stream_key_margin_days: 7
    )

    Application.put_env(:cadence_mission_runtime, :ingress_journal,
      completed_stream_retention_ms: 20 * 86_400_000 + 1
    )

    assert Retention.replay_horizon_days() == 21 + 7
  end

  test "the observation retention is what the runtime passes to Platform's rules" do
    Application.put_env(:cadence_mission_runtime, :test_observation_store, retention_days: 12)

    assert Retention.platform_settings() == [observation_days: 12]
  end
end
