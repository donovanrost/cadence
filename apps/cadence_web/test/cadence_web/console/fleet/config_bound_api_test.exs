defmodule CadenceWeb.Console.Fleet.ConfigBoundAPITest do
  @moduledoc """
  QA-12701 (R130): the refusals of a full change set and of a rollback that would undo too much
  have a code, a status and the numbers the console words them with.
  """
  use CadenceWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Cadence.Fleet.ChangeSets.{ChangeRow, Ledger, Limits, OpRow}
  alias Cadence.Platform.Repo
  alias CadenceWeb.TestFixtures

  @who %{"kind" => "user", "id" => "user-1", "name" => "Mira K."}

  setup do
    org = TestFixtures.persist_org!()
    alice = TestFixtures.persist_user!(display_name: "Alice")
    TestFixtures.grant_membership!(alice, org)
    mission = TestFixtures.persist_mission!(org)

    %{
      alice: alice,
      org_id: org.organization_id,
      mission_id: mission.mission_id,
      base: "/api/v1/missions/#{mission.mission_id}/config"
    }
  end

  defp call(c, :get, path), do: c.alice |> TestFixtures.member_conn() |> get(c.base <> path)

  defp call(c, :post, path, body),
    do: c.alice |> TestFixtures.member_conn() |> post(c.base <> path, body)

  defp craft(i),
    do: %{
      "kind" => "spacecraft",
      "action" => "create",
      "document" => %{"display_name" => "Craft #{i}", "scid" => 700 + i}
    }

  test "a stage past the bound is a 409 change_set_full with the numbers", c do
    staged =
      c |> call(:post, "/stage", %{"summary" => "One", "ops" => [craft(1)]}) |> json_response(201)

    set_id = staged["data"]["change_set_id"]

    [%{change_id: change_id}] =
      Repo.all(
        from(ch in ChangeRow,
          where: ch.change_set_id == ^set_id,
          select: %{change_id: ch.change_id}
        )
      )

    limit = Limits.max_set_ops()

    rows =
      for i <- 1..(limit - 1) do
        %{
          op_id: "op-pad-#{i}",
          change_id: change_id,
          change_set_id: set_id,
          organization_id: c.org_id,
          mission_id: c.mission_id,
          position: i,
          kind: "spacecraft",
          entity_id: "pad-#{i}",
          action: "delete",
          payload: %{},
          base: %{},
          touched_paths: []
        }
      end

    rows |> Enum.chunk_every(2_000) |> Enum.each(&Repo.insert_all(OpRow, &1))

    body =
      c |> call(:post, "/stage", %{"summary" => "Two", "ops" => [craft(2)]}) |> json_response(409)

    assert %{
             "code" => "change_set_full",
             "details" => %{"limit" => ^limit, "staged" => ^limit, "adding" => 1}
           } = body["error"]
  end

  test "a rollback past the bound is a 422 rollback_too_large with the numbers", c do
    head = Ledger.ensure_head(c.org_id, c.mission_id)

    entries =
      for i <- 1..(Limits.max_rollback_entries() + 1),
          do: %{
            kind: "spacecraft",
            entity_id: "gone-#{i}",
            op: :create,
            previous: nil,
            proposed: nil
          }

    attrs = %{
      kind: "change_set",
      applied_by: @who,
      submitted_by: @who,
      applied_at: DateTime.utc_now(),
      reason: "Seed",
      summary: "Seed"
    }

    Repo.transaction(fn ->
      {:ok, _} = Ledger.record(Ledger.lock_head(c.org_id, c.mission_id), attrs, entries)
    end)

    assert head.revision_number == 1

    limit = Limits.max_rollback_entries()
    body = c |> call(:get, "/rollback?to=1") |> json_response(422)

    assert %{
             "code" => "rollback_too_large",
             "details" => %{"entries" => entries, "limit" => ^limit}
           } = body["error"]

    assert entries == limit + 1
  end
end
