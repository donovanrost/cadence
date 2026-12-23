defmodule Cadence.Fleet.CatalogListsReadTest do
  @moduledoc """
  QA-2110 and QA-2111: the mission-model revisions list names importers in batched statements
  (the count does not grow with the revisions), and the catalog index reads what it shows (names
  and format keys), never the uploaded source file's blob column.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.CatalogOverview
  alias Cadence.Fleet.MissionModelApprovals
  alias Cadence.Models.Catalog
  alias Cadence.Models.Catalog.Actor
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope

  setup do
    org = "org-catalog-lists-#{System.unique_integer([:positive])}"
    mid = "mission-catalog-lists-#{System.unique_integer([:positive])}"
    %{organization: organization} = persist_mission_scope(org, mid)
    %{org: org, mid: mid, scope: scope(organization, "viewer-a")}
  end

  test "the revisions list runs the same statements for 2 and 20 revisions", c do
    import!(c, 2)
    {small_rows, small} = count(fn -> MissionModelApprovals.list(c.scope, c.mid, "candidate") end)
    import!(c, 18)
    {large_rows, large} = count(fn -> MissionModelApprovals.list(c.scope, c.mid, "candidate") end)

    assert length(small_rows) == 2
    assert length(large_rows) == 20
    assert small == large, "2 revisions: #{small} statements, 20 revisions: #{large}"
  end

  test "the batched first importer is the first of each revision's importers", c do
    import!(c, 3)
    ids = c.scope |> MissionModelApprovals.list(c.mid, "candidate") |> Enum.map(& &1.id)

    expected =
      Map.new(ids, &{&1, c.org |> Catalog.model_importers(c.mid, &1) |> List.first()})

    assert Catalog.first_model_importers(c.org, c.mid, ids) == expected
    assert Enum.all?(Map.values(expected), &(&1 == "viewer-a"))
  end

  test "the catalog index selects no source-file column", c do
    import!(c, 2)
    {index, _count, queries} = capture(fn -> CatalogOverview.index(c.org, c.mid, nil) end)

    assert [_ | _] = index.database.import_runs
    assert Enum.all?(index.database.import_runs, &is_binary(&1.file_name))

    reading_blob = Enum.filter(queries, &(&1 =~ "source_artifact"))

    assert reading_blob == [],
           "statements reading the source file:\n#{Enum.join(reading_blob, "\n")}"
  end

  defp import!(c, n) do
    for _ <- 1..n do
      {:ok, actor} = Actor.from_scope(scope_of(c))
      Fixtures.persist_imported_revision!(c.org, c.mid, approve: false, requested_by: actor)
    end
  end

  defp scope_of(c), do: c.scope

  defp scope(organization, user_id) do
    Scope.new(%{
      user:
        User.new(%{user_id: user_id, email: "#{user_id}@example.test", display_name: user_id}),
      organization_id: organization.organization_id,
      organization: organization,
      organization_membership:
        OrganizationMembership.new(%{
          user_id: user_id,
          organization_id: organization.organization_id,
          role: :organization_admin
        })
    })
  end

  defp count(fun) do
    {result, n, _queries} = capture(fun)
    {result, n}
  end

  # The statements the calling process runs inside `fun`.
  defp capture(fun) do
    test_pid = self()
    handler = "catalog-lists-#{System.unique_integer([:positive])}"
    {:ok, agent} = Agent.start_link(fn -> [] end)

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid, do: Agent.update(agent, &[metadata.query | &1])
      end,
      nil
    )

    try do
      result = fun.()
      queries = agent |> Agent.get(& &1) |> Enum.reverse()
      {result, length(queries), queries}
    after
      :telemetry.detach(handler)
      Agent.stop(agent)
    end
  end
end
