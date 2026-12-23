defmodule Cadence.Fleet.ChangeSets.LedgerPagingTest do
  @moduledoc """
  R91 (QA-2106): a revision's entries, a comparison and an entity's history are read a page at a
  time by keyset, and the pages together are exactly what the unpaged reads returned.
  """
  use Cadence.DataCase, async: false

  alias Cadence.DataCase
  alias Cadence.Fleet.ChangeSets.{Ledger, Status}
  alias Cadence.Platform.Repo

  @actor %{"kind" => "system", "id" => "t", "name" => "T"}

  setup do
    org = "org-paging-#{System.unique_integer([:positive])}"
    mission = "mission-paging-#{System.unique_integer([:positive])}"
    DataCase.persist_mission_scope(org, mission)
    Ledger.ensure_head(org, mission)
    %{org: org, mission: mission}
  end

  defp doc(n), do: %{"display_name" => "P", "size" => n}

  defp entry(entity, previous, proposed),
    do: %{
      kind: "spacecraft_profile",
      entity_id: entity,
      op: if(previous, do: :update, else: :create),
      previous: previous,
      proposed: proposed
    }

  defp record!(c, entries) do
    {:ok, revision} =
      Repo.transaction(fn ->
        head = Ledger.lock_head(c.org, c.mission)

        attrs = %{
          kind: "change_set",
          applied_by: @actor,
          submitted_by: @actor,
          applied_at: DateTime.utc_now(),
          reason: "r",
          summary: "r"
        }

        {:ok, revision} = Ledger.record(head, attrs, entries)
        revision
      end)

    revision
  end

  test "a revision's entries page by position and add up", c do
    revision = record!(c, for(i <- 1..7, do: entry("e#{i}", nil, doc(i))))

    {:ok, first} = Status.get_revision(c.org, c.mission, revision.revision_number, limit: 3)
    assert length(first.entries) == 3
    assert first.entry_total == 7
    assert first.next_after == 2

    {:ok, second} =
      Status.get_revision(c.org, c.mission, revision.revision_number, limit: 3, after: 2)

    {:ok, last} =
      Status.get_revision(c.org, c.mission, revision.revision_number, limit: 3, after: 5)

    assert length(second.entries) == 3 and second.next_after == 5
    assert length(last.entries) == 1 and last.next_after == nil

    ids = Enum.map(first.entries ++ second.entries ++ last.entries, & &1.entity_id)
    assert ids == for(i <- 1..7, do: "e#{i}")
  end

  test "an exact multiple of the page size ends on a page with no next", c do
    revision = record!(c, for(i <- 1..4, do: entry("e#{i}", nil, doc(i))))

    {:ok, page} =
      Status.get_revision(c.org, c.mission, revision.revision_number, limit: 2, after: 1)

    assert length(page.entries) == 2 and page.next_after == nil
  end

  test "a comparison pages by entity, folds the ends and drops an entity that came back", c do
    record!(c, [entry("a", nil, doc(1)), entry("b", nil, doc(1)), entry("c", nil, doc(1))])
    record!(c, [entry("a", doc(1), doc(2)), entry("b", doc(1), doc(2))])
    record!(c, [entry("b", doc(2), doc(1)), entry("a", doc(2), doc(3))])

    {:ok, all} = Status.compare(c.mission, 1, 4)
    assert Enum.map(all.entries, & &1.entity_id) == ["a", "b", "c"]
    assert all.entry_total == 3

    assert [%{revisions: [2, 3, 4], op: :create}, %{revisions: [2, 3, 4]}, %{revisions: [2]}] =
             all.entries

    {:ok, first} = Status.compare(c.mission, 1, 4, limit: 1)
    assert [%{entity_id: "a"}] = first.entries
    assert first.next_after == "spacecraft_profile:a"

    {:ok, second} = Status.compare(c.mission, 1, 4, limit: 1, after: {"spacecraft_profile", "a"})
    assert [%{entity_id: "b"}] = second.entries
    assert second.next_after == "spacecraft_profile:b"

    # b went 1 to 2 to 1 inside (2, 4]: no net change, so it is not listed.
    {:ok, mid} = Status.compare(c.mission, 2, 4)
    assert [%{entity_id: "a", op: :update, revisions: [3, 4]}] = mid.entries
    assert mid.entry_total == 1
  end

  test "an entity's history pages by revision number, newest first", c do
    for i <- 1..5,
        do: record!(c, [entry("h", if(i > 1, do: doc(i - 1)), doc(i)), entry("o", nil, doc(i))])

    page = Status.entity_revisions(c.org, c.mission, "spacecraft_profile", "h", limit: 2)
    assert Enum.map(page.revisions, & &1.revision) == [6, 5]
    assert page.next_before == 5
    assert [%{entity_id: "h"}] = hd(page.revisions).entries

    older =
      Status.entity_revisions(c.org, c.mission, "spacecraft_profile", "h", limit: 2, before: 5)

    assert Enum.map(older.revisions, & &1.revision) == [4, 3]

    last =
      Status.entity_revisions(c.org, c.mission, "spacecraft_profile", "h", limit: 5, before: 3)

    assert Enum.map(last.revisions, & &1.revision) == [2]
    assert last.next_before == nil
  end
end
