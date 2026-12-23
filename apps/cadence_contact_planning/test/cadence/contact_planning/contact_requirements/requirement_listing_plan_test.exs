defmodule Cadence.ContactPlanning.ContactRequirements.RequirementListingPlanTest do
  @moduledoc """
  R103 (QA-2221): a page of the requirements list reads a page's rows, not the mission's. The
  statement is explained (`EXPLAIN ANALYZE`) in a mission of 2,000 requirements, each edited once (two
  versions each): the rows its scans read stay within a page's worth, and the plan has no sort and
  no full scan.
  """
  use Cadence.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Cadence.ContactPlanning.ContactRequirements.RequirementListing

  alias Cadence.ContactPlanning.ContactRequirements.Store.{
    ContactRequirementRow,
    ContactRequirementVersionRow
  }

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Repo
  alias Ecto.Adapters.SQL

  @limit 50
  @period 3
  @base ~U[2026-06-01 00:00:00.000000Z]

  @filters [
    none: %{},
    state: %{state: :closed},
    spacecraft: %{spacecraft_id: :second},
    source: %{source: :template}
  ]

  # Every filter matches one requirement in `@period` (the world is built that way), so the index
  # walk to a page's `@limit + 1` matches reads about `(@limit + 1) * @period` requirements, and
  # their current versions: the same in a mission of 200 and of 2,000. The bound is the page's, not
  # a comparison with a small mission: in a mission with fewer matches than a page the walk reads
  # the whole mission, and what a tiny table's plan reads depends on the planner's estimate (BUG-ORCH-13).
  @page_reads 2 * (@limit + 1) * @period

  for {name, filters} <- @filters do
    test "a page reads a page's rows in 2,000 requirements, filter #{name}" do
      filters = Map.merge(%{limit: @limit}, unquote(Macro.escape(filters)))
      large = world("large", 2_000) |> scan(filters, "large")

      refute large.sort?, "the plan sorts: #{inspect(large.nodes)}"

      refute large.seq_scan?,
             "the plan scans a requirements table in full: #{inspect(large.nodes)}"

      assert large.rows <= @page_reads,
             "a page read #{large.rows} rows of 2,000 requirements (a page's worth is #{@page_reads}): " <>
               inspect(large.nodes)
    end
  end

  test "pages by cursor reach every requirement once, newest first, at the cost of the first page" do
    {org, mission} = world = world("deep", 2_000)
    first = RequirementListing.page(org, mission, %{limit: @limit})
    assert length(first.entries) == @limit
    assert is_binary(first.next_cursor)

    {pages, ids} = walk(org, mission, %{limit: 250}, nil, 0, [])
    assert pages == 8
    assert length(ids) == 2_000 and length(Enum.uniq(ids)) == 2_000
    assert ids == Enum.sort_by(ids, &String.to_integer(hd(Regex.run(~r/(\d+)$/, &1))), :desc)

    # A deep page reads what the first page reads.
    {:ok, cursor} = RequirementListing.decode_cursor(first.next_cursor)
    deep = scan(world, %{limit: @limit, after: cursor}, "deep")
    top = scan(world, %{limit: @limit}, "deep")
    assert deep.rows <= top.rows
    refute deep.sort?
  end

  test "an edit between pages moves the requirement to the front, never repeats or loses one" do
    {org, mission} = world("edit", 120)
    first = RequirementListing.page(org, mission, %{limit: 50})
    {:ok, cursor} = RequirementListing.decode_cursor(first.next_cursor)

    # The oldest requirement is edited: it now sorts first, ahead of the cursor.
    oldest = "req-#{mission}-1"

    Repo.update_all(from(r in ContactRequirementRow, where: r.contact_requirement_id == ^oldest),
      set: [current_version_at: DateTime.add(@base, 10_000, :second)]
    )

    rest = RequirementListing.page(org, mission, %{limit: 200, after: cursor})
    ids = Enum.map(rest.entries, fn {requirement, _} -> requirement.contact_requirement_id end)
    seen = Enum.map(first.entries, fn {requirement, _} -> requirement.contact_requirement_id end)
    assert Enum.empty?(seen -- (seen -- ids)), "a requirement was shown twice"
    # The edited one moved ahead of the cursor: not here a second time, and no other is lost.
    refute oldest in ids
    assert length(ids) == 69
    assert rest.next_cursor == nil
  end

  test "a cursor is read back, and anything else is not a cursor" do
    row = %ContactRequirementRow{current_version_at: @base, contact_requirement_id: "req-1"}

    assert {:ok, {@base, "req-1"}} =
             row |> RequirementListing.cursor() |> RequirementListing.decode_cursor()

    assert :error = RequirementListing.decode_cursor("not a cursor")
    assert :error = RequirementListing.decode_cursor(Base.url_encode64("2026|", padding: false))
  end

  defp walk(org, mission, filters, cursor, pages, ids) do
    page = RequirementListing.page(org, mission, Map.put(filters, :after, cursor))
    shown = Enum.map(page.entries, fn {requirement, _} -> requirement.contact_requirement_id end)

    case page.next_cursor do
      nil ->
        {pages + 1, ids ++ shown}

      next ->
        {:ok, cursor} = RequirementListing.decode_cursor(next)
        walk(org, mission, filters, cursor, pages + 1, ids ++ shown)
    end
  end

  defp world(tag, count) do
    %{organization: org, mission: mission} =
      persist_mission_scope("org-r103-#{tag}", "mission-r103-#{tag}")

    for {craft, index} <- Enum.with_index(craft(tag)) do
      spacecraft =
        Spacecraft.new(%{
          spacecraft_id: craft,
          mission_id: mission.mission_id,
          display_name: craft,
          scid: 100 + index
        })

      {:ok, _spacecraft} = SpacecraftStore.persist_spacecraft(org.organization_id, spacecraft)
    end

    for chunk <- Enum.chunk_every(1..count, 250) do
      requirements = Enum.map(chunk, &requirement(org, mission, &1))
      versions = Enum.flat_map(chunk, &versions(org, mission, tag, &1))
      Repo.insert_all(ContactRequirementRow, requirements)
      Repo.insert_all(ContactRequirementVersionRow, versions)
    end

    Repo.query!("ANALYZE contact_planning.contact_requirements")
    Repo.query!("ANALYZE contact_planning.contact_requirement_versions")
    {org.organization_id, mission.mission_id}
  end

  defp requirement(org, mission, n) do
    at = DateTime.add(@base, n, :second)

    %{
      contact_requirement_id: id(mission, n),
      organization_id: org.organization_id,
      mission_id: mission.mission_id,
      current_version: 2,
      current_version_at: DateTime.add(@base, n * 2 + 2, :second),
      lifecycle_state: if(rem(n, @period) == 0, do: "closed", else: "active"),
      created_by: "user-r103",
      lifecycle_changed_by: "user-r103",
      lifecycle_changed_at: at,
      lifecycle_reason: "created",
      inserted_at: at,
      updated_at: at
    }
  end

  defp versions(org, mission, tag, n) do
    for version <- [1, 2] do
      at = DateTime.add(@base, n * 2 + version, :second)

      %{
        contact_requirement_version_id: "#{id(mission, n)}-v#{version}",
        contact_requirement_id: id(mission, n),
        organization_id: org.organization_id,
        mission_id: mission.mission_id,
        version: version,
        spacecraft_id: Enum.at(craft(tag), rem(n, 3)),
        service_direction: "downlink",
        contact_intent: "recurring_payload_downlink",
        earliest_start: at,
        latest_end: DateTime.add(at, 3_600, :second),
        success_measure: "any_contact",
        contact_count: 1,
        minimum_separation_seconds: 0,
        priority: "routine",
        rationale: "",
        metadata: if(rem(n, @period) == 1, do: %{"value" => %{"generation" => %{}}}, else: %{}),
        content_sha256: String.duplicate("a", 64),
        created_by: "user-r103",
        created_at: at
      }
    end
  end

  defp craft(tag), do: Enum.map(~w(a b c), &"spacecraft-r103-#{tag}-#{&1}")

  defp resolve(%{spacecraft_id: :second} = filters, tag),
    do: %{filters | spacecraft_id: Enum.at(craft(tag), 1)}

  defp resolve(filters, _tag), do: filters

  defp id(mission, n), do: "req-#{mission.mission_id}-#{n}"

  # Explains the list statement and totals what its scans read.
  defp scan({organization_id, mission_id}, filters, tag) do
    filters = resolve(filters, tag)
    query = RequirementListing.query(organization_id, mission_id, filters)

    [%{"Plan" => plan}] =
      SQL.explain(Repo, :all, query, analyze: true, format: :map)

    nodes = flatten(plan)

    scans = Enum.filter(nodes, &String.contains?(&1["Node Type"], "Scan"))

    %{
      nodes: Enum.map(nodes, &{&1["Node Type"], &1["Relation Name"]}),
      sort?: Enum.any?(nodes, &(&1["Node Type"] == "Sort")),
      seq_scan?: Enum.any?(scans, &(&1["Node Type"] == "Seq Scan")),
      rows: scans |> Enum.map(&(&1["Actual Rows"] * &1["Actual Loops"])) |> Enum.sum()
    }
  end

  defp flatten(%{"Plans" => children} = node), do: [node | Enum.flat_map(children, &flatten/1)]
  defp flatten(node), do: [node]
end
