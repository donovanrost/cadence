defmodule CadenceWeb.Scaling.MissionHealthSamplerScalingTest do
  @moduledoc """
  R60 (QA-CPA01): the reads of the mission health sampler (`Schedule.health_sample/2` and
  `Queue.health_sample/4`, what `MissionHealthSampler` calls per mission every 15 s) cost the
  open set and the last day, not the mission's history. A world is a mission with a fixed open
  set (2 pending commands, 2 active live contacts, 2 realizations of the last hour) and `history`
  commands released, and contacts booked and realized, days ago (4 vs 40).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Commanding.Queue
  alias Cadence.Contacts.Schedule
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @day 86_400

  setup_all do
    %{history: Scaling.worlds(&world/1)}
  end

  defp world(history) do
    world = ScalingWorlds.mission(spacecraft: 4, history: max(history, 2))
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = DateTime.utc_now()
    old = DateTime.add(now, -5 * @day)
    naive = &(&1 |> DateTime.to_naive() |> NaiveDateTime.truncate(:microsecond))
    stamp = naive.(now)

    requests = Queue.list_command_requests(org, mission)

    entries =
      for {request, index} <- Enum.with_index(requests, 1) do
        pending? = index <= 2

        %{
          command_queue_entry_id: "entry-history-#{mission}-#{index}",
          organization_id: org,
          mission_id: mission,
          command_request_id: request.command_request_id,
          source_endpoint_ref: request.source_endpoint_ref,
          queue_lane_key: request.source_endpoint_ref,
          queue_sequence: index,
          lifecycle_state: if(pending?, do: "pending", else: "released"),
          expires_at: naive.(DateTime.add(if(pending?, do: now, else: old), -60)),
          enqueued_at: naive.(if(pending?, do: DateTime.add(now, -120), else: old)),
          inserted_at: stamp,
          updated_at: stamp
        }
      end

    for chunk <- Enum.chunk_every(entries, 500),
        do: Repo.insert_all("command_queue_entries", chunk, prefix: "commanding")

    {scheduled, realized} = contacts(org, mission, history, now, naive)

    for chunk <- Enum.chunk_every(scheduled, 500),
        do: Repo.insert_all("scheduled_contacts", chunk, prefix: "contacts")

    for chunk <- Enum.chunk_every(realized, 500),
        do: Repo.insert_all("realized_contacts", chunk, prefix: "contacts")

    world
  end

  defp contacts(org, mission, history, now, naive) do
    recent = for n <- 1..2, do: {"recent-#{n}", DateTime.add(now, -n * 600), "completed"}
    live = for n <- 1..2, do: {"live-#{n}", DateTime.add(now, -n * 60), "active"}

    aged =
      for n <- 1..history,
          do: {"aged-#{n}", DateTime.add(now, -(5 * @day + n * 900)), "completed"}

    rows =
      for {name, at, state} <- recent ++ live ++ aged do
        id = "#{name}-#{mission}"
        stamp = naive.(now)

        scheduled = %{
          scheduled_contact_id: "scheduled-#{id}",
          organization_id: org,
          mission_id: mission,
          starts_at: naive.(DateTime.add(at, -5)),
          lifecycle_state: "realized",
          inserted_at: stamp
        }

        realized = %{
          realized_contact_id: "realized-#{id}",
          scheduled_contact_id: "scheduled-#{id}",
          organization_id: org,
          mission_id: mission,
          clock_mode: "live",
          contact_intents: ["telemetry_downlink"],
          lifecycle_state: state,
          realized_at: naive.(at),
          inserted_at: stamp
        }

        {scheduled, realized}
      end

    {Enum.map(rows, &elem(&1, 0)), Enum.map(rows, &elem(&1, 1))}
  end

  test "Schedule.health_sample is the open set and the last day whatever the history", ctx do
    Scaling.assert_scales(
      ctx.history,
      [endpoint: "Schedule.health_sample", quantity: :history],
      fn world ->
        since = DateTime.add(DateTime.utc_now(), -@day)

        Scaling.block(fn ->
          sample = Schedule.health_sample(world.mission.mission_id, since)
          assert sample.expected_live_downlink == 2
          assert length(sample.realizations) == 4
          sample
        end)
      end
    )
  end

  test "Queue.health_sample is the open set and the last day whatever the history", ctx do
    Scaling.assert_scales(
      ctx.history,
      [endpoint: "Queue.health_sample", quantity: :history],
      fn world ->
        now = DateTime.utc_now()

        Scaling.block(fn ->
          sample =
            Queue.health_sample(
              world.org.organization_id,
              world.mission.mission_id,
              now,
              DateTime.add(now, -@day)
            )

          assert sample.pending == 2
          assert length(sample.deadlines) == 2
          sample
        end)
      end
    )
  end
end
