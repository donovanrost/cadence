defmodule Cadence.Platform.Architecture.ReadsWritesTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.ReadsWrites

  @row "Cadence.Contacts.Passes.ContactRow"

  test "a write naming a foreign schema in one clause is flagged" do
    source = """
    defmodule Cadence.Contacts.PassViews.Thing do
      alias Cadence.Contacts.Passes.ContactRow
      alias Cadence.Platform.Repo

      def touch(id), do: Repo.update_all(from(c in ContactRow, where: c.id == ^id), set: [x: 1])
    end
    """

    assert ReadsWrites.written(source, MapSet.new([@row])) == MapSet.new([@row])
  end

  test "reading a foreign schema, or writing elsewhere, is not flagged" do
    source = """
    defmodule Cadence.Contacts.PassViews.Thing do
      alias Cadence.Contacts.Passes.ContactRow
      alias Cadence.Platform.Repo
      alias Cadence.Contacts.PassViews.Own

      def list, do: Repo.all(ContactRow)
      def save(attrs), do: Repo.insert(Own.changeset(attrs))
    end
    """

    assert ReadsWrites.written(source, MapSet.new([@row])) == MapSet.new()
  end

  test "Ecto.Multi counts as a write and grouped aliases resolve" do
    source = """
    defmodule Cadence.Contacts.PassViews.Thing do
      alias Cadence.Contacts.Passes.{ContactRow, Other}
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
    @contacts "Cadence.Contacts.Passes"

    test "a write-verb function of a feature's module is flagged, a read is not" do
      source = """
      defmodule Cadence.Contacts.PassViews.Thing do
        alias Cadence.Contacts.Passes

        def act(scope), do: Passes.acknowledge_booking_conflict(scope, "m", "id")
        def look(id), do: Passes.fetch_realized_contact("o", "m", id)
        def paths(c), do: Passes.resolve_contact_paths_many(c)
      end
      """

      assert ReadsWrites.written_calls(
               "Cadence.Contacts.PassViews.Thing",
               source,
               MapSet.new([@contacts])
             ) ==
               [{@contacts, :acknowledge_booking_conflict}]
    end

    test "the allow-list passes the reviewed calls only" do
      source = """
      defmodule Cadence.Workspace.MissionHealthSampler do
        alias Cadence.Platform.Observability, as: Obs

        def sample(r), do: Obs.record_metric(r, "m", 1, %{})
        def other(r), do: Obs.persist_event(r)
      end
      """

      assert ReadsWrites.written_calls(
               "Cadence.Workspace.MissionHealthSampler",
               source,
               MapSet.new(["Cadence.Platform.Observability"])
             ) == [{"Cadence.Platform.Observability", :persist_event}]
    end
  end
end
