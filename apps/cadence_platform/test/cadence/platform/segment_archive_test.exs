defmodule Cadence.Platform.SegmentArchiveTest do
  use ExUnit.Case, async: true
  @moduletag :tmp_dir

  alias Cadence.Platform.SegmentArchive

  @day ~U[2026-11-25 12:00:00Z]

  test "object keys are mission, day, segment id", %{} do
    assert SegmentArchive.object_key("m1", @day, "s1") == "m1/2026-11-25/s1.bin"
    assert SegmentArchive.object_key("m1", ~D[2026-11-25], "s1") == "m1/2026-11-25/s1.bin"
  end

  test "new ids carry the archive's prefix" do
    assert "thing_" <> _ = SegmentArchive.new_id("thing")
  end

  test "store and load round-trip; an identical store is idempotent", %{tmp_dir: base} do
    entries = [%{"a" => 1}, %{"a" => 2}]
    assert {:ok, key, size} = SegmentArchive.store(base, "m1", @day, "s1", entries)
    assert {:ok, ^key, ^size} = SegmentArchive.store(base, "m1", @day, "s1", entries)
    assert {:ok, ^entries} = SegmentArchive.load(base, key)
    assert SegmentArchive.present?(base, key)
    assert SegmentArchive.present?(nil, key)
  end

  test "different bytes under one key are a collision", %{tmp_dir: base} do
    assert {:ok, key, _} = SegmentArchive.store(base, "m1", @day, "s1", [%{"a" => 1}])

    assert {:error, {:archive_segment_identity_collision, path}} =
             SegmentArchive.store(base, "m1", @day, "s1", [%{"a" => 2}])

    assert path == Path.join(base, key)
  end

  test "a write that cannot happen is a write failure", %{tmp_dir: base} do
    File.write!(Path.join(base, "m1"), "a file where the mission directory should be")

    assert {:error, {:archive_segment_write_failed, _path, _reason}} =
             SegmentArchive.store(base, "m1", @day, "s1", [])
  end

  test "load reports a missing object and bytes that are not a segment", %{tmp_dir: base} do
    assert {:error, {:archive_segment_read_failed, _, :enoent}} =
             SegmentArchive.load(base, "m/none.bin")

    File.write!(Path.join(base, "junk.bin"), :erlang.term_to_binary(%{other: 1}))
    assert {:error, {:archive_segment_decode_failed, _}} = SegmentArchive.load(base, "junk.bin")
  end

  test "remove tolerates a missing file; remove_many prunes emptied directories on request",
       %{tmp_dir: base} do
    {:ok, key, _} = SegmentArchive.store(base, "m1", @day, "s1", [])
    {:ok, kept, _} = SegmentArchive.store(base, "m2", @day, "s2", [])

    assert :ok = SegmentArchive.remove(base, "m1/none.bin")
    assert :ok = SegmentArchive.remove_many(base, [key, "m1/none.bin"], "test")
    assert File.dir?(Path.join(base, "m1/2026-11-25"))

    {:ok, key, _} = SegmentArchive.store(base, "m1", @day, "s1", [])
    assert :ok = SegmentArchive.remove_many(base, [key], "test", prune_directories: true)
    refute File.dir?(Path.join(base, "m1/2026-11-25"))
    assert SegmentArchive.present?(base, kept)
  end
end
