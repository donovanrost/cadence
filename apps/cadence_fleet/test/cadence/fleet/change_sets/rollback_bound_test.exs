defmodule Cadence.Fleet.ChangeSets.RollbackBoundTest do
  @moduledoc """
  QA-12701 (R130): a rollback undoes at most `Limits.max_rollback_entries/0` ledger entries, so its
  ops, its `outside` list and its reverted revisions are finite; it is refused before the entries
  load, with the numbers. Its summary names a range, not every revision, so it fits the 500 bytes a
  change summary may have.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.ChangeSets
  alias Cadence.Fleet.ChangeSets.{Ledger, Limits}
  alias Cadence.Fleet.Configuration.Rollback
  alias Cadence.Platform.Repo

  @max Limits.max_rollback_entries()
  @who %{"kind" => "user", "id" => "user-1", "name" => "Mira K."}

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("rbound")
    %{org: org, mission: mission, scope: member_scope(org, :organization_admin, "Mira")}
  end

  # Revision `n` of the ledger records `entries` entries of absent craft (nothing to undo).
  defp record(c, entries) do
    head = Ledger.ensure_head(c.org, c.mission)

    list =
      for i <- 1..entries//1 do
        %{
          kind: "spacecraft",
          entity_id: "gone-#{head.revision_number}-#{i}",
          op: :create,
          previous: nil,
          proposed: nil
        }
      end

    attrs = %{
      kind: "change_set",
      applied_by: @who,
      submitted_by: @who,
      applied_at: DateTime.utc_now(),
      reason: "Seed the ledger",
      summary: "Seed"
    }

    Repo.transaction(fn ->
      head = Ledger.lock_head(c.org, c.mission)
      {:ok, _} = Ledger.record(head, attrs, list)
    end)
  end

  test "a rollback of exactly the bound plans; one entry more is refused with the numbers", c do
    record(c, @max)
    assert {:ok, %{reverts: [2]}} = ChangeSets.plan_rollback(c.org, c.mission, 1)

    record(c, 1)

    assert {:error, {:rollback_too_large, %{entries: entries, limit: @max}}} =
             ChangeSets.plan_rollback(c.org, c.mission, 1)

    assert entries == @max + 1
    # A later target undoes only the last revision.
    assert {:ok, %{reverts: [3]}} = ChangeSets.plan_rollback(c.org, c.mission, 2)
  end

  test "the refusal reaches the preview and the stage unchanged", c do
    record(c, @max + 1)
    assert {:error, {:rollback_too_large, _}} = Rollback.preview(c.scope, c.mission, 1)
    assert {:error, {:rollback_too_large, _}} = Rollback.stage(c.scope, c.mission, 1)
  end

  test "reverting hundreds of revisions has a summary a change may carry", c do
    for _ <- 1..300, do: record(c, 1)
    assert {:ok, plan} = ChangeSets.plan_rollback(c.org, c.mission, 1)
    assert length(plan.reverts) == 300
    assert plan.summary == "Roll back to r1 (reverts r2 to r301)"
    assert byte_size(plan.summary) <= 500
  end
end
