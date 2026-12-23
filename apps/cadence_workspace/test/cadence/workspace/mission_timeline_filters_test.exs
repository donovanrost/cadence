defmodule Cadence.Workspace.MissionTimelineFiltersTest do
  @moduledoc """
  R45 (QA-2311): a page filtered by console kind or spacecraft is the same events, in the same
  order, as reading everything, merging and filtering after; its cursor walks both stores with no
  duplicate and no gap; and `workspace.timeline_console_kind/3` is `EventLog.Classify.kind/1`.

  Not async: one mission's rows are read whole and counted.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contribution.MissionEvents.Entry
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Workspace.EventLog.Classify
  alias Cadence.Workspace.MissionEvents.Projection
  alias Cadence.Workspace.MissionTimeline

  @org "org-timeline-filters"
  @mission "mission-timeline-filters"
  @at ~U[2026-09-01 00:00:00.000000Z]

  setup do
    persist_mission_scope(@org, @mission)

    for {craft, endpoint} <- [{"craft-a", "endpoint-a"}, {"craft-b", "endpoint-b"}] do
      assert {:ok, _} =
               SpacecraftStore.persist_spacecraft(
                 @org,
                 Spacecraft.new(%{
                   spacecraft_id: craft,
                   mission_id: @mission,
                   display_name: craft
                 })
               )

      assert {:ok, _} =
               Cadence.SourceEndpointFixtures.persist(
                 @org,
                 SourceEndpoint.new(%{
                   source_endpoint_id: endpoint,
                   mission_id: @mission,
                   spacecraft_id: craft
                 })
               )
    end

    seed_mixed_history()
    :ok
  end

  describe "a filtered page is the merge-then-filter result" do
    test "by each console kind, paged across both stores" do
      for kind <- ~w(limit contact command config operator data) do
        expected = reference(&(Classify.kind(&1) == kind))
        assert expected != [], "the fixture has no #{kind} event"
        assert walk(console_kinds: [kind]) == expected, "kind #{kind}"
      end
    end

    test "by several kinds at once" do
      expected = reference(&(Classify.kind(&1) in ["contact", "config"]))
      assert walk(console_kinds: ["contact", "config"]) == expected
    end

    test "by each spacecraft, endpoint-derived events included" do
      for craft <- ["craft-a", "craft-b"] do
        expected = reference(&(&1.spacecraft_id == craft))
        assert length(expected) > 3
        assert walk(spacecraft_id: craft) == expected, craft
      end
    end

    test "by a plane of two spacecraft" do
      expected = reference(&(&1.spacecraft_id in ["craft-a", "craft-b"]))
      assert walk(spacecraft_id: ["craft-a", "craft-b"]) == expected
    end

    test "by kind and spacecraft together" do
      expected = reference(&(&1.spacecraft_id == "craft-a" and Classify.kind(&1) == "data"))
      assert expected != []
      assert walk(spacecraft_id: "craft-a", console_kinds: ["data"]) == expected
    end

    test "an empty plane is an empty page" do
      assert %{entries: [], next_cursor: nil} =
               MissionTimeline.page_for_mission(@org, @mission, spacecraft_id: [])
    end
  end

  test "the cursor walks the unfiltered history with no duplicate and no gap" do
    expected = reference(fn _entry -> true end)
    ids = walk([])
    assert ids == expected
    assert ids == Enum.uniq(ids)
    assert length(ids) > 20
  end

  test "a page reads one bounded page of each store, not the newest thousand" do
    handler = "timeline-rows-#{System.unique_integer([:positive])}"
    test_pid = self()

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measure, meta, _config ->
        case meta.result do
          {:ok, %{num_rows: rows}} -> send(test_pid, {:query, meta.query, rows})
          _failed -> :ok
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    for opts <- [[], [console_kinds: ["data"]], [spacecraft_id: "craft-a"]] do
      MissionTimeline.page_for_mission(@org, @mission, [limit: 3] ++ opts)
    end

    stores =
      Enum.filter(drain([]), fn {query, _rows} ->
        query =~ ~r/FROM "(workspace"\."mission_events|platform"\."operational_events)"/ and
          query =~ "LIMIT"
      end)

    assert length(stores) == 6
    assert Enum.all?(stores, fn {_query, rows} -> rows <= 4 end), inspect(stores)
  end

  describe "workspace.timeline_console_kind/3 is Classify.kind/1" do
    test "over every kind, source record kind and category of a projected entry" do
      kinds =
        ~w(source_watermark_advanced source_health_degraded limit_definition_activated
           scheduled_contact_interval contact_booked_off_plan limit_violation
           binding_set_activated config_revision_applied dashboard_published command_released)

      source_record_kinds =
        [nil | ~w(limit_event contact_action managed_action_request combined_downlink_record
           downlink_diagnostic config_revision operational_event)]

      categories = ~w(operations transport runtime health)

      for kind <- kinds, srk <- source_record_kinds, category <- categories do
        entry = %Entry{
          kind: String.to_atom(kind),
          source_record_kind: srk && String.to_atom(srk),
          category: String.to_atom(category)
        }

        assert sql_kind(kind, srk, category) == Classify.kind(entry),
               inspect({kind, srk, category})
      end
    end

    test "over every kind and category of an operational event, by what it projects to" do
      for kind <- OperationalEvents.registered_kinds(),
          category <- Event.categories() do
        [entry | _] =
          %{
            event("grid", @at)
            | kind: kind,
              category: category,
              payload: %{binding_set_id: "bs", binding_set_version: 1}
          }
          |> Projection.project_operational_event()

        assert sql_operational_kind(kind, category) == Classify.kind(entry),
               inspect({kind, category})
      end
    end
  end

  # What the old read gave: everything merged, then filtered in Elixir, newest first.
  defp reference(keep) do
    %{entries: entries} = MissionTimeline.page_for_mission(@org, @mission, limit: 10_000)
    entries |> Enum.filter(keep) |> Enum.map(& &1.mission_event_id)
  end

  defp walk(opts, cursor \\ nil, acc \\ [], rounds \\ 100)
  defp walk(_opts, _cursor, _acc, 0), do: flunk("cursor did not terminate")

  defp walk(opts, cursor, acc, rounds) do
    page = MissionTimeline.page_for_mission(@org, @mission, [limit: 4, cursor: cursor] ++ opts)
    acc = acc ++ Enum.map(page.entries, & &1.mission_event_id)

    case page.next_cursor do
      nil -> acc
      next -> walk(opts, next, acc, rounds - 1)
    end
  end

  defp drain(acc) do
    receive do
      {:query, query, rows} -> drain([{query, rows} | acc])
    after
      0 -> acc
    end
  end

  defp sql_kind(kind, srk, category) do
    %{rows: [[value]]} =
      Repo.query!("SELECT workspace.timeline_console_kind($1, $2, $3)", [kind, srk, category])

    value
  end

  defp sql_operational_kind(kind, category) do
    %{rows: [[value]]} =
      Repo.query!(
        "SELECT workspace.timeline_console_kind($1, 'operational_event', workspace.timeline_category($2, $1))",
        [Atom.to_string(kind), Atom.to_string(category)]
      )

    value
  end

  # Both stores, interleaved, with ties in time, an override, and three ways to name a spacecraft.
  defp seed_mixed_history do
    operational = [
      {:source_health_degraded, :data_source, %{spacecraft_id: "craft-a"}},
      {:source_watermark_settled, :data_source, %{source_endpoint_ref: "endpoint-a"}},
      {:scheduled_contact_canceled, :contact, %{spacecraft_id: "craft-b"}},
      {:dashboard_published, :dashboard, %{}},
      {:transport_event_handled, :comms, %{source_endpoint_ref: "endpoint-b"}},
      {:managed_capability_initialized, :runtime, %{spacecraft_id: "craft-a"}},
      {:binding_set_activated, :runtime, %{spacecraft_id: "craft-b"}},
      {:limit_definition_activated, :limits, %{}},
      {:source_health_degraded, :data_source, %{source_endpoint_ref: "endpoint-a"}},
      {:dashboard_archived, :dashboard, %{spacecraft_id: "craft-a"}}
    ]

    for {{kind, category, scope}, i} <- Enum.with_index(operational, 1), copy <- 1..3 do
      persist(%{
        event("op-#{i}-#{copy}", DateTime.add(@at, i * 2 + div(copy, 3)))
        | kind: kind,
          category: category,
          scope: scope,
          payload: %{binding_set_id: "bs", binding_set_version: 1, capability_instance_id: "ci"}
      })
    end

    projected =
      for {{kind, srk, category, craft}, i} <-
            Enum.with_index(
              [
                {:limit_violation, :limit_event, :health, "craft-a"},
                {:contact_acquired, :contact_action, :operations, "craft-b"},
                {:command_released, :managed_action_request, :operations, "craft-a"},
                {:limit_violation, :limit_event, :health, nil},
                {:config_applied, :config_revision, :operations, "craft-b"},
                {:source_watermark_advanced, :other_record, :health, "craft-a"}
              ],
              1
            ),
          copy <- 1..3 do
        Entry.new(%{
          mission_event_id: "projected-#{i}-#{copy}",
          mission_id: @mission,
          occurred_at: DateTime.add(@at, i * 3 + div(copy, 3)),
          category: category,
          kind: kind,
          severity: :info,
          title: "Projected #{i}",
          source_record_kind: srk,
          source_record_id: "p-#{i}-#{copy}",
          spacecraft_id: craft,
          source_endpoint_ref: if(is_nil(craft), do: "endpoint-a")
        })
      end

    assert {:ok, 18} = Projection.persist_entries(Repo, projected)

    # An override of an operational event by a canonical row of another category.
    {:ok, original} = MissionTimeline.fetch_for_mission(@org, @mission, "mission_event:op-4-1")

    assert {:ok, 1} =
             Projection.persist_entries(Repo, [
               %{original | category: :transport, severity: :warning}
             ])
  end

  defp persist(event), do: assert({:ok, _} = OperationalEvents.persist_event(event))

  defp event(id, at),
    do:
      Event.new(%{
        event_id: id,
        organization_id: @org,
        mission_id: @mission,
        occurred_at: at,
        category: :data_source,
        kind: :source_health_degraded,
        severity: :info,
        subject: %{kind: :data_source, id: "flight"},
        current: %{status: "degraded"}
      })
end
