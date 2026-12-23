defmodule Cadence.Platform.ScopedSettingsHistoryManyTest do
  @moduledoc """
  R108a: `ScopedSettings.history_many/4` reads several scopes and sections in one statement and
  gives, for each scope and section, what `history/4` gives for it alone, newest version first.
  `since` keeps the later revisions and every migration revision.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedSettings
  alias Cadence.Platform.ScopedSettings.RevisionRow

  @org "org-history-many"
  @base ~U[2026-01-01 00:00:00.000000Z]
  @sections ["cadence.governance", "cadence.pass_review"]

  setup do
    for mission <- ["m-1", "m-2"], do: persist_mission_scope(@org, mission)
    persist_mission_scope("org-history-other", "m-other")

    revision!(nil, "cadence.governance", 1, 1)
    revision!(nil, "cadence.governance", 2, 5)
    revision!(nil, "cadence.pass_review", 1, 2)
    revision!("m-1", "cadence.governance", 1, 3)
    revision!("m-1", "cadence.pass_review", 1, 1, %{"migration" => %{"governance_kept" => true}})
    revision!("m-1", "cadence.pass_review", 2, 6)
    revision!("m-2", "cadence.governance", 1, 4)
    revision!("m-1", "cadence.configuration", 1, 4)
    :ok
  end

  test "each scope and section reads as history/4 reads it alone" do
    many = ScopedSettings.history_many(@org, [nil, "m-1", "m-2"], @sections)

    for scope <- [nil, "m-1", "m-2"], section <- @sections do
      alone =
        @org
        |> ScopedSettings.history(scope, section, limit: :all)
        |> Enum.map(&Map.merge(&1, %{mission_id: scope, section_id: section}))

      assert Enum.filter(many, &(&1.mission_id == scope and &1.section_id == section)) == alone
    end

    refute Enum.any?(many, &(&1.section_id == "cadence.configuration"))
  end

  test "another organization's revisions are not read" do
    revision!(nil, "cadence.governance", 1, 1, %{}, "org-history-other")
    assert [] == ScopedSettings.history_many("org-history-none", [nil], @sections)
    assert length(ScopedSettings.history_many(@org, [nil], @sections)) == 3
  end

  test "since keeps what was saved at or after it, and every migration revision" do
    since = DateTime.add(@base, 4 * 60, :second)
    kept = ScopedSettings.history_many(@org, [nil, "m-1", "m-2"], @sections, since)

    assert Enum.sort(Enum.map(kept, &{&1.mission_id, &1.section_id, &1.version})) ==
             Enum.sort([
               {nil, "cadence.governance", 2},
               {"m-1", "cadence.pass_review", 1},
               {"m-1", "cadence.pass_review", 2},
               {"m-2", "cadence.governance", 1}
             ])
  end

  defp revision!(mission, section, version, minute, extra \\ %{}, org \\ @org) do
    Repo.insert!(
      RevisionRow.changeset(%{
        revision_id: "hm-#{org}-#{mission}-#{section}-#{version}",
        organization_id: org,
        scope_key: if(mission, do: "mission:#{mission}", else: "organization"),
        section_id: section,
        version: version,
        document: Map.merge(%{"value" => %{}, "allow_override" => true}, extra),
        actor_id: "u",
        actor_name: "x"
      })
    )
    |> Ecto.Changeset.change(inserted_at: DateTime.add(@base, minute * 60, :second))
    |> Repo.update!()
  end
end
