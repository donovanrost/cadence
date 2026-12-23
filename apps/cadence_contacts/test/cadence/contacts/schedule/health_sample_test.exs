defmodule Cadence.Contacts.Schedule.HealthSampleTest do
  @moduledoc """
  R60 (QA-CPA01): `Schedule.health_sample/2` equals what the mission health sampler computed
  from the mission's whole contact lists (live downlink expectation, realization
  delay pairs) on a mixed fixture,.
  (That its cost does not grow with the history is `MissionHealthSamplerScalingTest`'s.)
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.{RealizedContact, ScheduledContact}
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.Path

  @org "org-health-sample"
  @mission "mission-health-sample"
  @now ~U[2026-12-01 12:00:00.000000Z]

  setup do
    persist_mission_scope(@org, @mission)
    :ok
  end

  # The computation the sampler had: every contact of the mission, filtered in Elixir.
  defp whole_history(since) do
    realized = Schedule.list_realized_contacts(@mission)
    scheduled = Schedule.list_scheduled_contacts(@mission)
    by_id = Map.new(scheduled, &{&1.scheduled_contact_id, &1})

    %{
      expected_live_downlink:
        Enum.count(realized, fn contact ->
          contact.lifecycle_state == :active and contact.clock_mode == :live and
            :telemetry_downlink in contact.contact_intents
        end),
      realizations:
        for contact <- realized,
            is_binary(contact.scheduled_contact_id),
            %ScheduledContact{} = pass <- [by_id[contact.scheduled_contact_id]],
            %DateTime{} = at <- [contact.realized_at],
            DateTime.compare(at, since) in [:gt, :eq] do
          %{
            realized_contact_id: contact.realized_contact_id,
            realized_at: at,
            scheduled_starts_at: pass.starts_at
          }
        end
    }
  end

  defp scheduled!(id, starts_at) do
    {:ok, _} =
      Schedule.persist_scheduled_contact(
        @org,
        ScheduledContact.new(%{
          scheduled_contact_id: id,
          mission_id: @mission,
          source_endpoint_refs: [],
          starts_at: starts_at,
          ends_at: DateTime.add(starts_at, 600),
          paths: [
            Path.new(%{path_id: "downlink", direction: :downlink, selection_role: :selected})
          ]
        })
      )
  end

  defp realized!(id, scheduled_id, realized_at, opts \\ []) do
    {:ok, _} =
      Schedule.persist_realized_contact(
        @org,
        RealizedContact.new(%{
          realized_contact_id: id,
          organization_id: @org,
          mission_id: @mission,
          scheduled_contact_id: scheduled_id,
          source_endpoint_refs: [],
          paths: [],
          contact_intents: Keyword.get(opts, :intents, [:telemetry_downlink]),
          clock_mode: Keyword.get(opts, :clock_mode, :live),
          lifecycle_state: Keyword.get(opts, :state, :active),
          realized_at: realized_at
        })
      )
  end

  defp mixed_fixture! do
    for {name, age_hours} <- [old: 72, older: 50, recent: 3, latest: 1] do
      scheduled!("sched-#{name}", DateTime.add(@now, -age_hours * 3_600 - 5))

      realized!("real-#{name}", "sched-#{name}", DateTime.add(@now, -age_hours * 3_600),
        state: :completed
      )
    end

    scheduled!("sched-live", DateTime.add(@now, -60))
    realized!("real-live", "sched-live", DateTime.add(@now, -55))
    realized!("real-replay", nil, DateTime.add(@now, -50), clock_mode: :replay)
    realized!("real-no-downlink", nil, DateTime.add(@now, -40), intents: [:command_window])
    realized!("real-hand-start", nil, DateTime.add(@now, -30))
    realized!("real-orphan", "sched-gone", DateTime.add(@now, -20), state: :completed)
  end

  test "equals the whole-history computation on a mixed fixture" do
    mixed_fixture!()
    since = DateTime.add(@now, -86_400)

    expected = whole_history(since)
    sample = Schedule.health_sample(@mission, since)

    assert expected.expected_live_downlink == 2
    assert length(expected.realizations) == 3
    assert sample.expected_live_downlink == expected.expected_live_downlink

    assert Enum.sort_by(sample.realizations, & &1.realized_contact_id) ==
             Enum.sort_by(expected.realizations, & &1.realized_contact_id)
  end

  test "a mission without contacts has no expectation" do
    assert %{expected_live_downlink: 0, realizations: []} =
             Schedule.health_sample("mission-without-contacts", @now)
  end
end
