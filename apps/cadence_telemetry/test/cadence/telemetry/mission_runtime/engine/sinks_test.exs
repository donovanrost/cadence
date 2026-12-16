defmodule Cadence.MissionRuntime.Engine.SinksTest do
  use ExUnit.Case, async: true

  alias Cadence.DataConnections.SourceWatermarks.Runtime.OutputSink, as: WatermarkSink
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.{Persistence, Plugins, Sinks}
  alias Cadence.Telemetry.Semantics.Runtime.OutputSink, as: ObservationSink
  alias Cadence.Telemetry.Storage.Runtime.OutputSink, as: TelemetrySink

  defmodule Recorder do
    @moduledoc false
    @behaviour Cadence.MissionRuntime.Engine.Contracts.OutputSink

    @impl true
    def init(%{name: name, test: test} = policy), do: {name, test, policy}

    @impl true
    def accepts?(output), do: output == :recorded

    @impl true
    def annotate(%{result: result}), do: %{annotated: result}

    @impl true
    def persist({name, test, policy}, prepared, _opts, persisted) do
      send(test, {:persist, name, Map.keys(persisted)})

      if policy[:fail?],
        do: {:error, {:failed, name}},
        else: {:ok, Map.put(persisted, name, length(prepared))}
    end

    @impl true
    def publish({name, test, _policy}, _opts, persisted) do
      send(test, {:publish, name, Map.keys(persisted) |> Enum.sort()})
      :ok
    end

    @impl true
    def hot_path?({_name, _test, policy}), do: Map.get(policy, :hot?, false)

    @impl true
    def record_hot_path({name, test, _policy}, _ctx, outputs) do
      send(test, {:hot, name, outputs})
      :ok
    end
  end

  defmodule Plugin do
    @moduledoc false
    def output_sinks, do: [Recorder]
  end

  defp sinks(policies),
    do: Sinks.init_all(for policy <- policies, do: {Plugin, Map.put(policy, :test, self())})

  test "sinks persist in order, each handed what the earlier ones returned, then publish in order" do
    sinks = sinks([%{name: :first}, %{name: :second}, %{name: :third}])

    assert :ok = Sinks.persist_all(sinks, [%{}], [])

    assert_received {:persist, :first, []}
    assert_received {:persist, :second, [:first]}
    assert_received {:persist, :third, [:first, :second]}

    # Nothing is published until every sink has persisted: the publish step follows them all.
    assert_received {:publish, :first, [:first, :second, :third]}
    assert_received {:publish, :second, [:first, :second, :third]}
    assert_received {:publish, :third, [:first, :second, :third]}
  end

  test "a batch the first sink already wrote goes on with the sinks after it, then every sink publishes" do
    sinks = sinks([%{name: :first}, %{name: :second}, %{name: :third}])

    assert :ok = Sinks.persist_after(sinks, Recorder, %{first: 1}, [])

    refute_received {:persist, :first, _persisted}
    assert_received {:persist, :second, [:first]}
    assert_received {:persist, :third, [:first, :second]}
    assert_received {:publish, :first, [:first, :second, :third]}
    assert_received {:publish, :second, [:first, :second, :third]}
    assert_received {:publish, :third, [:first, :second, :third]}
  end

  test "a failing sink after the written one stops the continued batch and nothing is published" do
    sinks = sinks([%{name: :first}, %{name: :second, fail?: true}, %{name: :third}])

    assert {:error, {:failed, :second}} = Sinks.persist_after(sinks, Recorder, %{}, [])

    refute_received {:persist, :third, _persisted}
    refute_received {:publish, _name, _persisted}
  end

  test "a failing sink stops the batch: later sinks do not run and nothing is published" do
    sinks = sinks([%{name: :first}, %{name: :second, fail?: true}, %{name: :third}])

    assert {:error, {:failed, :second}} = Sinks.persist_all(sinks, [%{}], [])

    assert_received {:persist, :first, []}
    assert_received {:persist, :second, [:first]}
    refute_received {:persist, :third, _persisted}
    refute_received {:publish, _name, _persisted}
  end

  test "an output no sink accepts is refused before any sink writes" do
    sinks = sinks([%{name: :only}])
    policy = Persistence.policy(%{}, %{}, sinks)

    assert Sinks.accepts?(sinks, :recorded)
    refute Sinks.accepts?(sinks, :other)

    result = %{
      raw_evidence: RawEvidence.new(%{mission_id: "m", evidence_id: "e", raw: <<>>}),
      packet_records: [],
      transfer_frame_records: [],
      protocol_anomalies: [],
      outputs: [:recorded, :other]
    }

    assert {:error, {:unsupported_output, :other}} =
             Persistence.persist_processing_results(policy, [result], [])

    refute_received {:persist, _name, _persisted}
  end

  test "annotations of every sink merge, and the hot path runs only the sinks that opt in" do
    sinks = sinks([%{name: :a}, %{name: :b, hot?: true}])

    assert Sinks.annotate_all(sinks, %{plans: %{}, result: :r}) == %{annotated: :r}
    assert Sinks.hot_path?(sinks)
    assert :ok = Sinks.record_hot_path(sinks, %{}, [:recorded])
    assert_received {:hot, :b, [:recorded]}
    refute_received {:hot, :a, _outputs}
  end

  test "the configured sinks are telemetry storage, then source watermarks, then observations" do
    assert Plugins.sinks() == [
             TelemetrySink,
             WatermarkSink,
             ObservationSink
           ]
  end
end
