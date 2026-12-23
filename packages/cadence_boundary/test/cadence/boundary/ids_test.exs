defmodule Cadence.Boundary.IdsTest do
  use Cadence.UnitCase, async: false

  alias Cadence.Boundary.Ids

  test "managed source endpoints keep their persisted format and decode spacecraft IDs" do
    endpoint_id = Ids.managed_source_endpoint_id("fleet:craft-2")

    assert endpoint_id == "spacecraft_runtime:fleet:craft-2"
    assert Ids.spacecraft_id_from_managed_source_endpoint(endpoint_id) == "fleet:craft-2"
    assert Ids.spacecraft_id_from_managed_source_endpoint("source_endpoint_2") == nil
    assert Ids.spacecraft_id_from_managed_source_endpoint(nil) == nil
  end

  test "only Cadence.Boundary.Ids defines the managed source endpoint prefix" do
    root = Path.expand("../../../../..", __DIR__)
    ids_path = Path.join(root, "packages/cadence_boundary/lib/cadence/boundary/ids.ex")

    paths = Path.wildcard(Path.join(root, "{apps,packages}/*/lib/**/*.{ex,exs}"))
    assert ids_path in paths

    for path <- paths -- [ids_path] do
      refute File.read!(path) =~ "spacecraft_runtime:", Path.relative_to(path, root)
    end
  end

  # #1296: an id is its prefix, its creation time and 80 random bits. No boot id, no sequence.
  test "new ids are unique, sort by creation, and carry no boot id or sequence" do
    ids = for _ <- 1..2_000, do: Ids.new("packet")

    assert length(Enum.uniq(ids)) == 2_000
    assert Enum.sort(ids) == ids

    for id <- ids do
      assert "packet_" <> rest = id
      assert rest =~ ~r/\A[0-9a-v]{27}\z/
      assert {:ok, ^id} = Ids.path_segment(id)
    end

    # The random part: two ids made in a row share their time digits at most.
    [first, second | _] = ids
    refute binary_part(first, 18, 16) == binary_part(second, 18, 16)
    assert :persistent_term.get({Ids, :boot_id}, nil) == nil
  end

  test "the time digits are the creation time in microseconds" do
    before = System.os_time(:microsecond)
    "packet_" <> rest = Ids.new("packet")
    later = System.os_time(:microsecond)

    {time, ""} = rest |> binary_part(0, 11) |> Integer.parse(32)
    assert time >= before and time <= later + 1_000
  end

  test "an opaque id is its prefix and 128 random bits: no time, no sequence" do
    ids = for _ <- 1..50, do: Ids.opaque("data_source")

    assert length(Enum.uniq(ids)) == 50

    for id <- ids do
      assert "data_source_" <> random = id
      assert random =~ ~r/\A[a-z2-7]{26}\z/
      assert {:ok, ^id} = Ids.path_segment(id)
    end
  end

  test "accepts only bounded persisted identifiers as path segments" do
    for identifier <- [
          "slash/id",
          "?query",
          "#fragment",
          "percent%20",
          "space id",
          "é",
          ".",
          "..",
          String.duplicate("a", 121)
        ] do
      assert {:error, :invalid_identifier} = Ids.path_segment(identifier)
    end

    max_identifier = String.duplicate("a", 120)
    assert {:ok, ^max_identifier} = Ids.path_segment(max_identifier)
  end
end
