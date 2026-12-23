defmodule Cadence.Contacts.OffPlanBookingEventsReadTest do
  @moduledoc """
  R45 (QA-2311): the off-plan bookings of a window are read in the same statements whether there
  are two or six of them (their pass rows are read together, not one `Passes.fetch` each).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.Contacts.OffPlanBookingEvents
  alias Cadence.ProviderChangeFixtures

  defp book(c, n, off_plan?) do
    attrs =
      c.reservation
      |> Map.from_struct()
      |> Map.merge(%{
        provider_reservation_id: "reservation-off-plan-#{n}",
        provider_contact_ref: nil,
        idempotency_key: "off-plan-key-#{n}",
        scheduled_contact_id: "schedule-off-plan-#{n}",
        starts_at: DateTime.add(c.reservation.starts_at, n * 3_600),
        ends_at: DateTime.add(c.reservation.ends_at, n * 3_600),
        metadata:
          if(off_plan?,
            do: %{
              "off_plan" => %{
                "booked_by" => %{"kind" => "user", "id" => "user-#{n}"},
                "booked_at" => DateTime.to_iso8601(DateTime.utc_now()),
                "note" => "Extra pass #{n}"
              }
            },
            else: %{}
          )
      })

    {:ok, _} = ProviderReservations.create_attempt(c.organization_id, attrs)
  end

  defp statements(fun) do
    handler = "off-plan-#{System.unique_integer([:positive])}"
    test_pid = self()

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measure, _meta, _config -> send(test_pid, :statement) end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)
    {result, count_messages(0)}
  end

  defp count_messages(count) do
    receive do
      :statement -> count_messages(count + 1)
    after
      0 -> count
    end
  end

  test "entries name the spacecraft and station, in the same statements for two or six bookings" do
    c = ProviderChangeFixtures.setup_contact()
    for n <- 1..2, do: book(c, n, true)
    book(c, 3, false)

    {two, two_statements} =
      statements(fn -> OffPlanBookingEvents.entries(c.organization_id, c.mission_id) end)

    assert length(two) == 2
    assert Enum.all?(two, &(&1.source_record_kind == :off_plan_booking and &1.spacecraft_id))
    assert Enum.all?(two, &(&1.summary =~ "Extra pass"))
    assert Enum.all?(two, &(&1.actor["id"] =~ "user-"))

    for n <- 4..7, do: book(c, n, true)

    {six, six_statements} =
      statements(fn -> OffPlanBookingEvents.entries(c.organization_id, c.mission_id) end)

    assert length(six) == 6
    assert six_statements == two_statements
  end
end
