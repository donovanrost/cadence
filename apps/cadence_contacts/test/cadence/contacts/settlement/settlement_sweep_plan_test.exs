defmodule Cadence.Contacts.Settlement.SettlementSweepPlanTest do
  @moduledoc """
  R158 (QA-MS3f01): reconcile's settlement sweep (`ContactSettlement.sweep_candidates/2`) and its
  replay pick (`ContactStore.list_unsettled/1`) read the contacts still to settle, not the
  mission's settled history. They were sequential scans of every realized contact of the mission
  (57,127 rows and 2,615 pages on the aged restore) to return none. The rows each statement reads
  stay the same at 200 and at 6,000 settled contacts, and the sweep still returns the open ones.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Settlement.ContactSettlement
  alias Cadence.Platform.Repo

  @org "org-sweep-plan"
  @mission "mission-sweep-plan"

  setup do
    persist_mission_scope(@org, @mission)
    :ok
  end

  # Ended contacts with a settled settlement, numbered `from..to`.
  defp settled!(from, to) do
    Repo.query!(
      """
      INSERT INTO contacts.realized_contacts
        (realized_contact_id, organization_id, mission_id, clock_mode, lifecycle_state,
         realized_at, metadata, inserted_at)
      SELECT 'settled-' || n, $1, $2, 'live', 'completed', now() AT TIME ZONE 'utc',
             jsonb_build_object('value', jsonb_build_object('settlement',
               jsonb_build_object('state', 'settled'))), now() AT TIME ZONE 'utc'
      FROM generate_series($3::int, $4::int) AS g(n)
      """,
      [@org, @mission, from, to]
    )
  end

  # The open set: 2 settling, 1 unsettled, one ended before settlement existed (no document), one active.
  defp open_set! do
    for {id, state, metadata} <- [
          {"open-1", "completed", ~s({"value": {"settlement": {"state": "settling"}}})},
          {"open-2", "stopped", ~s({"value": {"settlement": {"state": "settling"}}})},
          {"open-3", "completed", ~s({"value": {"settlement": {"state": "unsettled"}}})},
          {"legacy", "completed", ~s({})},
          {"live", "active", ~s({})}
        ] do
      Repo.query!(
        """
        INSERT INTO contacts.realized_contacts
          (realized_contact_id, organization_id, mission_id, clock_mode, lifecycle_state,
           realized_at, metadata, inserted_at, path_documents)
        VALUES ($1, $2, $3, 'live', $4, now() AT TIME ZONE 'utc', $5::jsonb,
                now() AT TIME ZONE 'utc',
                '{"items": []}'::jsonb)
        """,
        [id, @org, @mission, state, Jason.decode!(metadata)]
      )
    end
  end

  defp analyze!, do: Repo.query!("ANALYZE contacts.realized_contacts")

  defp scanned_rows(query) do
    [%{"Plan" => plan}] = Repo.explain(:all, query, analyze: true, format: :map)

    plan
    |> scans()
    |> Enum.filter(fn {_type, relation, _rows} -> relation == "realized_contacts" end)
  end

  defp scans(%{"Node Type" => type, "Relation Name" => relation} = node) do
    # Rows the node examined: the ones it returned and the ones its filter threw away.
    examined =
      (node["Actual Rows"] + Map.get(node, "Rows Removed by Filter", 0) +
         Map.get(node, "Rows Removed by Index Recheck", 0)) * node["Actual Loops"]

    [{type, relation, examined} | children(node)]
  end

  defp scans(node), do: children(node)
  defp children(node), do: node |> Map.get("Plans", []) |> Enum.flat_map(&scans/1)

  defp rows_read(query), do: query |> scanned_rows() |> Enum.map(&elem(&1, 2)) |> Enum.sum()

  defp queries do
    [
      settling: ContactStore.settling_query(@mission),
      settling_all_missions: ContactStore.settling_query(nil),
      unsettled: ContactStore.unsettled_query(@mission)
    ]
  end

  test "the sweeps read the contacts still to settle, whatever the settled history" do
    open_set!()
    settled!(1, 200)
    analyze!()
    small = for {name, query} <- queries(), do: {name, rows_read(query)}

    settled!(201, 6_000)
    analyze!()
    large = for {name, query} <- queries(), do: {name, rows_read(query)}

    assert small == large, "rows read at 200 vs 6,000 settled: #{inspect({small, large})}"
    assert Enum.all?(large, fn {_name, rows} -> rows <= 3 end), inspect(large)
  end

  test "the sweep returns the settling contacts and the legacy ones that still run" do
    open_set!()
    settled!(1, 50)

    ids = fn running ->
      for c <- ContactSettlement.sweep_candidates(@mission, running), do: c.realized_contact_id
    end

    assert ids.([]) == ["open-1", "open-2"]
    assert ids.(["legacy", "live", "settled-1"]) == ["legacy", "open-1", "open-2"]
    assert [%{realized_contact_id: "open-3"}] = ContactStore.list_unsettled(@mission)
  end
end
