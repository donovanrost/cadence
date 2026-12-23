defmodule Cadence.Contacts.ContactStations.QueueSourceTest do
  @moduledoc """
  R40 (QA-2213): the queue's missed-pass issue finds each spacecraft's next booked pass by reading
  the passes of the spacecraft that missed one (the whole next week of them, not cut at 500), and
  reads nothing of the fleet's bookings when no pass was missed.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.ContactStations.QueueSource
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  setup do
    c = ProviderChangeFixtures.setup_contact()
    now = DateTime.utc_now()
    Map.merge(c, %{now: now, query: Query.new(c.admin_scope, c.mission_id, now)})
  end

  defp missed!(c, spacecraft_id, n) do
    at = c.now |> DateTime.add(-7_200) |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

    {1, _} =
      Repo.insert_all(
        "contact_pass_results",
        [
          %{
            provider_reservation_id: "missed-#{c.mission_id}-#{n}",
            organization_id: c.organization_id,
            mission_id: c.mission_id,
            provider_id: "provider-x",
            spacecraft_id: spacecraft_id,
            planned_aos: at,
            planned_los: NaiveDateTime.add(at, 600),
            planned_seconds: 600,
            outcome: "missed",
            owner: "us",
            disputable: false,
            observations: %{},
            result_document: %{},
            inserted_at: at,
            updated_at: at
          }
        ],
        prefix: "contacts"
      )
  end

  test "with nothing missed there are no issues", c do
    assert QueueSource.issues(c.query) == []
  end

  test "a spacecraft that missed a pass is raised with its next booked pass", c do
    missed!(c, c.reservation.spacecraft_id, 1)

    assert [issue] = QueueSource.issues(c.query)
    assert issue.id == "missed_pass:#{c.reservation.spacecraft_id}"
    assert issue.fields.next_contact.reservation_id == c.reservation.provider_reservation_id
    # The next booking is tomorrow, beyond the six hours that would keep it at P2.
    assert issue.priority == 1
    assert issue.count == 1
  end

  test "a spacecraft that missed a pass and has no booking has no next contact", c do
    missed!(c, "spacecraft-without-bookings", 1)

    assert [issue] = QueueSource.issues(c.query)
    assert issue.id == "missed_pass:spacecraft-without-bookings"
    assert issue.fields.next_contact == nil
    assert issue.priority == 1
    assert issue.due_at == nil
  end
end
