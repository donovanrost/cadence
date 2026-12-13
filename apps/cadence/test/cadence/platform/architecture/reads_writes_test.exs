defmodule Cadence.Platform.Architecture.ReadsWritesTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.ReadsWrites

  @row "Cadence.Control.Contacts.ContactRow"

  test "a write naming a foreign schema in one clause is flagged" do
    source = """
    defmodule Cadence.Reads.Thing do
      alias Cadence.Control.Contacts.ContactRow
      alias Cadence.Platform.Repo

      def touch(id), do: Repo.update_all(from(c in ContactRow, where: c.id == ^id), set: [x: 1])
    end
    """

    assert ReadsWrites.written(source, MapSet.new([@row])) == MapSet.new([@row])
  end

  test "reading a foreign schema, or writing elsewhere, is not flagged" do
    source = """
    defmodule Cadence.Reads.Thing do
      alias Cadence.Control.Contacts.ContactRow
      alias Cadence.Platform.Repo
      alias Cadence.Reads.Own

      def list, do: Repo.all(ContactRow)
      def save(attrs), do: Repo.insert(Own.changeset(attrs))
    end
    """

    assert ReadsWrites.written(source, MapSet.new([@row])) == MapSet.new()
  end

  test "Ecto.Multi counts as a write and grouped aliases resolve" do
    source = """
    defmodule Cadence.Reads.Thing do
      alias Cadence.Control.Contacts.{ContactRow, Other}
      alias Ecto.Multi

      def run(row), do: Multi.new() |> Multi.update(:a, ContactRow.changeset(row, %{}))
    end
    """

    assert ReadsWrites.written(source, MapSet.new([@row])) == MapSet.new([@row])
  end

  test "unparseable source is not flagged" do
    assert ReadsWrites.written("defmodule do", MapSet.new([@row])) == MapSet.new()
  end

  describe "written_calls/3" do
    @contacts "Cadence.Control.Contacts"

    test "a write-verb function of a plane module is flagged, a read is not" do
      source = """
      defmodule Cadence.Reads.Thing do
        alias Cadence.Control.Contacts

        def act(scope), do: Contacts.acknowledge_booking_conflict(scope, "m", "id")
        def look(id), do: Contacts.fetch_realized_contact("o", "m", id)
        def paths(c), do: Contacts.resolve_contact_paths_many(c)
      end
      """

      assert ReadsWrites.written_calls("Cadence.Reads.Thing", source, MapSet.new([@contacts])) ==
               [{@contacts, :acknowledge_booking_conflict}]
    end

    test "the allow-list passes the reviewed calls only" do
      source = """
      defmodule Cadence.Reads.ContactStartAttention do
        alias Cadence.Control.Contacts

        def acknowledge(s), do: Contacts.acknowledge_missed_contact_start(s, "m", "id")
        def other(s), do: Contacts.acknowledge_lost_settlement(s, "m", "id")
      end
      """

      assert ReadsWrites.written_calls(
               "Cadence.Reads.ContactStartAttention",
               source,
               MapSet.new([@contacts])
             ) == [{@contacts, :acknowledge_lost_settlement}]
    end
  end
end
