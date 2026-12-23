defmodule Cadence.Fleet.CatalogRolloutTest do
  @moduledoc "Catalog C3 rollout: each pinned spacecraft counts in exactly one bucket."
  use ExUnit.Case, async: true

  alias Cadence.Fleet.CatalogRollout

  defp row(version, count, override_pinned, already),
    do: %{
      spacecraft_type_id: "p1",
      spacecraft_type_version: version,
      count: count,
      override_pinned: override_pinned,
      already_on_revision: already
    }

  test "override first, then already on the revision, else movable; default moves only the current version" do
    profile = %{
      spacecraft_type_id: "p1",
      display_name: "Block 1",
      version: 3,
      catalog_revision_id: "rev-a"
    }

    # The buckets of the old fixture: current version (cur-move, cur-on, cur-own), older (old-move,
    # old-own-on pinned to its own catalog AND already on the target: once, as override).
    rollout =
      CatalogRollout.build(%{
        revision_id: "rev-b",
        numbers: %{"rev-a" => 3, "rev-b" => 4},
        profiles: [profile],
        counts: [row(3, 3, 1, 1), row(2, 1, 0, 0), row(1, 1, 1, 0)],
        unprofiled_count: 1
      })

    assert rollout.revision == %{id: "rev-b", number: 4, label: "rev 4"}
    assert rollout.unprofiled_count == 1

    assert [
             %{
               id: "p1",
               name: "Block 1",
               current_revision: %{id: "rev-a", number: 3, label: "rev 3"},
               spacecraft_count: 5,
               on_current_version: 3,
               on_older_versions: 2,
               override_pinned: 2,
               already_on_revision: 1,
               moves_default: 1,
               moves_all: 2
             } = row
           ] = rollout.profiles

    assert row.override_pinned + row.already_on_revision + row.moves_all == row.spacecraft_count
  end

  test "a profile with no catalog and no spacecraft" do
    profile = %{
      spacecraft_type_id: "p2",
      display_name: "Bare",
      version: 1,
      catalog_revision_id: nil
    }

    assert %{profiles: [%{current_revision: nil, spacecraft_count: 0, moves_all: 0}]} =
             CatalogRollout.build(%{
               revision_id: "rev-b",
               numbers: %{},
               profiles: [profile],
               counts: [],
               unprofiled_count: 0
             })
  end
end
