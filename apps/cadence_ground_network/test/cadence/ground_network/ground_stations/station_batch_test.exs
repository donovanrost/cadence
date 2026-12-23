defmodule Cadence.GroundNetwork.GroundStations.StationBatchTest do
  @moduledoc """
  QA-13001 (R134): a run of ground-station ops is checked and written together, and gives the
  verdicts and rows the ops give one by one: an op sees what the ones before it would have written.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Fleet.Configuration
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore

  setup do
    on_exit(with_approval_required(false))
    %{organization_id: org, mission_id: mission} = configuration_mission("station-batch")
    %{org: org, mission: mission, alice: member_scope(org, :member, "Alice")}
  end

  test "a code another op of the run holds refuses the later op, naming the first", ctx do
    preview =
      preview(ctx, [
        create(%{"display_name" => "Inuvik", "code" => "INU"}),
        create(%{"display_name" => "Kiruna", "code" => "INU"})
      ])

    assert [%{errors: [error]}] = errors(preview)
    assert %{path: "code", message: "Inuvik already uses this station reference."} = error
    assert preview.verdict == :no_go
  end

  test "a code an op of the run frees can be taken by a later op, not an earlier one", ctx do
    [held] = apply_ops(ctx, "Held", [create(%{"display_name" => "Inuvik", "code" => "INU"})])

    freed = [edit(held, "code", "INV"), create(%{"display_name" => "Kiruna", "code" => "INU"})]
    assert preview(ctx, freed).verdict == :go

    too_early = Enum.reverse(freed)
    assert [%{errors: [%{path: "code"}]}] = errors(preview(ctx, too_early))
  end

  test "a code a station outside the run holds refuses the op", ctx do
    apply_ops(ctx, "Held", [create(%{"display_name" => "Inuvik", "code" => "INU"})])

    assert [%{errors: [%{message: "Inuvik already uses this station reference."}]}] =
             ctx
             |> preview([create(%{"display_name" => "Kiruna", "code" => "INU"})])
             |> errors()
  end

  test "a run of creates, edits and archives is written as the ops say", ctx do
    [one, two] =
      apply_ops(ctx, "Two", [
        create(%{"display_name" => "Inuvik", "code" => "INU"}),
        create(%{"display_name" => "Kiruna", "code" => "KIR"})
      ])

    [three | _] =
      apply_ops(ctx, "Run", [
        create(%{
          "display_name" => "Svalbard",
          "code" => "SVB",
          "latitude_deg" => 78.2,
          "longitude_deg" => 15.4
        }),
        edit(one, "display_name", "Inuvik Arctic"),
        %{kind: "ground_station", action: :delete, entity_id: two}
      ])

    assert {:ok, %{display_name: "Inuvik Arctic", code: "INU"}} =
             GroundStationStore.fetch_ground_station(ctx.org, ctx.mission, one)

    assert {:error, :ground_station_not_found} =
             GroundStationStore.fetch_ground_station(ctx.org, ctx.mission, two)

    assert {:ok, %{display_name: "Svalbard", location: %{latitude_deg: 78.2}}} =
             GroundStationStore.fetch_ground_station(ctx.org, ctx.mission, three)
  end

  test "applying station creates and edits costs the same statements for 5 and 50" do
    small = measure(5)
    large = measure(50)
    assert small == large, "5 stations: #{small} statements, 50 stations: #{large}"
  end

  defp measure(n) do
    %{organization_id: org, mission_id: mission} = configuration_mission("station-count-#{n}")
    ctx = %{org: org, mission: mission, alice: member_scope(org, :member, "Alice")}
    ids = apply_ops(ctx, "Seed", stations(n, "A"))

    ops = stations(n, "B") ++ Enum.map(ids, &edit(&1, "region", "Arctic"))
    {:ok, staged} = Configuration.stage(ctx.alice, ctx.mission, %{summary: "Run"}, ops)
    {result, queries} = count(fn -> submit(ctx, staged) end)
    assert {:ok, %{state: :applied}} = result
    queries
  end

  defp stations(n, tag) do
    for i <- 1..n,
        do:
          create(%{
            "display_name" => "Station #{tag}#{i}",
            "code" => "#{tag}#{i}",
            "latitude_deg" => 10.0 + i / 10,
            "longitude_deg" => 20.0 + i / 10
          })
  end

  defp submit(%{alice: alice, mission: mission}, staged) do
    Configuration.submit(alice, mission, staged.change_set_id, %{
      reason: "Station batch test",
      expected_version: staged.version
    })
  end

  defp count(fun) do
    test_pid = self()
    handler = "station-batch-#{System.unique_integer([:positive])}"
    counter = :counters.new(1, [])

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(counter, 1, 1)
      end,
      nil
    )

    try do
      {fun.(), :counters.get(counter, 1)}
    after
      :telemetry.detach(handler)
    end
  end

  defp preview(ctx, ops) do
    {:ok, preview} = Configuration.preview(ctx.alice, ctx.mission, {:ops, ops})
    preview
  end

  defp errors(preview) do
    preview.checks |> Enum.find(&(&1.key == "validation")) |> Map.fetch!(:items)
  end

  defp create(document), do: %{kind: "ground_station", action: :create, document: document}

  defp edit(id, path, value),
    do: %{
      kind: "ground_station",
      action: :update,
      entity_id: id,
      changes: [%{path: path, value: value}]
    }

  defp apply_ops(%{alice: alice, mission: mission}, summary, ops) do
    {:ok, staged} = Configuration.stage(alice, mission, %{summary: summary}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(alice, mission, staged.change_set_id, %{
        reason: "Test change: " <> summary,
        expected_version: staged.version
      })

    staged.entity_ids
  end
end
