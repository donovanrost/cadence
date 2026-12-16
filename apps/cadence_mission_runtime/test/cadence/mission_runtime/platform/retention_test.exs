defmodule Cadence.Platform.RetentionTest do
  use Cadence.UnitCase, async: false

  alias Cadence.Platform.Retention

  setup do
    saved =
      for key <- [:retention],
          do: {key, Application.get_env(:cadence_platform, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        if value == nil,
          do: Application.delete_env(:cadence_platform, key),
          else: Application.put_env(:cadence_platform, key, value)
      end
    end)

    :ok
  end

  test "completed jobs keep fourteen days unless configured otherwise" do
    assert Retention.background_job_days() == 14

    Application.put_env(:cadence_platform, :retention, background_job_days: 21)
    assert Retention.background_job_days() == 21
  end

  test "no sweepers run when retention is off, and each enabled rule gets one" do
    rules = [
      Cadence.Platform.Jobs.Retention,
      Cadence.MissionRuntime.Engine.PartitionStreamKeys.Retention,
      Cadence.MissionRuntime.IngressArchive.Retention
    ]

    assert Retention.children(rules, enabled?: false) == []

    # The ingress archive rule needs a configured filesystem archive; the stream-key rule does not.
    children = Retention.children(rules, Keyword.merge(Retention.settings(), enabled?: true))

    assert Enum.all?(
             children,
             &match?({Cadence.Platform.Retention.Sweeper, [rule: _]}, &1)
           )

    assert Cadence.MissionRuntime.Engine.PartitionStreamKeys.Retention in Enum.map(
             children,
             fn {_m, opts} ->
               opts[:rule]
             end
           )

    assert Cadence.Platform.Jobs.Retention in Enum.map(children, fn {_m, opts} -> opts[:rule] end)
  end

  test "what other layers decide is passed in: the sweepers get it and the default classes follow it" do
    rules = [Cadence.Platform.OperationalEvents.Retention]
    settings = Keyword.merge(Retention.settings(), enabled?: true)

    assert [{Cadence.Platform.Retention.Sweeper, opts}] =
             Retention.children(rules, settings, observation_days: 12)

    assert opts[:rule] == Cadence.Platform.OperationalEvents.Retention
    assert opts[:passed] == [observation_days: 12]

    assert Retention.operational_event_days([observation_days: 12], :runtime) == 12
    assert Retention.operational_event_days([observation_days: 12], :watermark) == 12
    assert Retention.operational_event_days([observation_days: 12], :settled) == 90
    # Without a value passed in, the platform default.
    assert Retention.operational_event_days([], :runtime) == 30
  end
end
