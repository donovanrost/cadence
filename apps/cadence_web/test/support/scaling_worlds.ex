defmodule CadenceWeb.ScalingWorlds do
  @moduledoc """
  Builds the worlds a scaling module measures, each in the calling process's sandbox (one world
  is a mission plus what the recipe says, see `Cadence.History.ScalingRecipe`).

  A world is `%{conn, base, org, mission, user, spacecraft, endpoints}`. `conn` is a signed-in
  member (organization admin), `token` its session token (for a socket), `base` the mission's API
  prefix.
  """

  import Ecto.Query, only: [from: 2]

  alias Cadence.Boundary.Ids
  alias Cadence.Commanding.Requests.Contracts.CommandRequest

  alias Cadence.{
    CommandAuthoringFixtures,
    CommandGroupFixtures,
    CommandMemberFixtures,
    ExactCommandAuthoringFixtures
  }

  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Fleet.ChangeSets.Ledger
  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.History.{Context, Profile, ScalingRecipe, World}
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Workspace.DashboardDefinitions.{DocumentCodec, Documents}
  alias CadenceWeb.{MissionReadModelFixtures, TestFixtures}

  @doc """
  A mission with `spacecraft` spacecraft, each with its managed source endpoint, and `history`
  command requests. Options: `:spacecraft` (default 1), `:history` (default 0), `:read_models`
  (default false: seed the single-spacecraft read models of `MissionReadModelFixtures` first,
  its spacecraft counting as the first of the fleet), `:stale` (default false: every spacecraft
  but a seeded one has a receipt two hours old, so it is stale, and a plane, one of two).
  """
  @spec mission(keyword()) :: map()
  def mission(opts \\ []) do
    fleet = Keyword.get(opts, :spacecraft, 1)
    history = Keyword.get(opts, :history, 0)
    days = Keyword.get(opts, :days, 0)

    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)

    seeded = seed_read_models(opts, org, mission)
    first = if seeded == [], do: 1, else: 2

    stale? = Keyword.get(opts, :stale, false)

    craft =
      seeded ++
        for i <- first..fleet//1,
            do: TestFixtures.persist_spacecraft!(mission, spacecraft_attrs(i, stale?))

    if stale?, do: insert_stale_receipts(mission.mission_id, craft -- seeded)

    endpoints = Enum.map(craft, &SourceEndpoints.managed_source_endpoint_id(&1.spacecraft_id))
    insert_history(org.organization_id, mission.mission_id, history, endpoints)
    insert_days(org, mission, craft, endpoints, days)

    %{
      conn: TestFixtures.member_conn(user),
      token: TestFixtures.member_session_token!(user),
      base: "/api/v1/missions/#{mission.mission_id}",
      org: org,
      user: user,
      mission: mission,
      spacecraft: craft,
      endpoints: endpoints
    }
  end

  defp spacecraft_attrs(i, false), do: ScalingRecipe.spacecraft(i)

  defp spacecraft_attrs(i, true),
    do: ScalingRecipe.spacecraft(i) ++ [metadata: %{"plane" => rem(i, 2) + 1}]

  # A current value received two hours ago: the spacecraft was heard, then went quiet. The caller
  # runs the node's current-value store in memory (`CurrentValueStore.ETS`), which needs no packet
  # behind the value.
  defp insert_stale_receipts(mission, craft) do
    at = DateTime.add(DateTime.utc_now(), -2 * 3_600, :second)

    samples =
      for %{spacecraft_id: id} <- craft do
        %Sample{
          sample_id: "stale-#{mission}-#{id}",
          mission_id: mission,
          spacecraft_id: id,
          point_id: "HK.stale",
          point_name: "HK.stale",
          packet_definition_id: "pd",
          packet_definition_version: 1,
          packet_id: "pk",
          evidence_id: "ev",
          raw_value: 1,
          engineering_value: 1,
          quality_state: :good,
          generation_time: at,
          receipt_time: at,
          provenance: %{}
        }
      end

    :ok = CurrentValueStore.record_samples(samples)
  end

  defp seed_read_models(opts, org, mission) do
    if Keyword.get(opts, :read_models, false) do
      suffix = "-#{System.unique_integer([:positive])}"

      MissionReadModelFixtures.seed_mission_read_models(org.organization_id, mission.mission_id,
        suffix: suffix
      )

      [%{spacecraft_id: "spacecraft-001" <> suffix}]
    else
      []
    end
  end

  # The second scaling quantity (P1 section 5): `days` of the shared recipe's command history at a
  # fixed fleet (`Cadence.History.World`, the same recipe the aged mission loads by COPY).
  defp insert_days(_org, _mission, _craft, _endpoints, 0), do: :ok

  defp insert_days(org, mission, craft, endpoints, days) do
    # Ids are hashes of the profile seed: one seed per world, so two worlds share no id.
    profile = %{
      Profile.with_days(Profile.load!(profile_path()), days)
      | seed: :erlang.phash2(mission.mission_id)
    }

    history_end = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    anchor =
      history_end
      |> NaiveDateTime.to_date()
      |> Date.add(-(days - 1))
      |> NaiveDateTime.new!(~T[00:00:00])

    spacecraft =
      for {c, endpoint} <- Enum.zip(craft, endpoints),
          do: %{
            "id" => c.spacecraft_id,
            "scid" => c.scid,
            "name" => c.display_name,
            "endpoint" => endpoint
          }

    ctx =
      Context.fixture(length(spacecraft), anchor, history_end,
        spacecraft: spacecraft,
        organization_id: org.organization_id,
        mission_id: mission.mission_id
      )

    # Parents before children (foreign keys): the order the product's own tables depend in.
    order =
      ~w(command_groups command_requests command_queue_entries command_release_attempts command_verifier_instances)

    for day <- 0..(days - 1),
        {name, rows} <- ordered(World.day(profile, ctx, day).tables, order),
        rows != [] do
      rows
      |> Enum.chunk_every(1_000)
      |> Enum.each(&Repo.insert_all(name, &1, prefix: "commanding"))
    end

    :ok
  end

  defp ordered(tables, order) do
    for name <- order, do: {name, Map.get(tables, "commanding." <> name, [])}
  end

  defp profile_path, do: Path.expand("../../../../dev/aged/profile.json", __DIR__)

  defp insert_history(_org, _mission, 0, _endpoints), do: :ok

  defp insert_history(org, mission, count, endpoints) do
    now = DateTime.utc_now()

    for i <- 1..count do
      attrs =
        Map.merge(ScalingRecipe.command_request(i, now, endpoints), %{
          command_request_id: Ids.new("command_request"),
          organization_id: org,
          mission_id: mission
        })

      CommandMemberFixtures.insert!(org, CommandRequest.new(attrs))
    end

    :ok
  end

  @doc """
  A mission of `fleet` spacecraft with the command model active; the first `targets` have a
  commandable pass. A world for the command group flow: besides `base`, `mission` and `org` it has
  `requester` and `approver` (organization admins, as connections), `token` (the requester's
  session, for a socket), the `body` of a group over the targets and `bodies` (one single-target
  group body per target).
  """
  @spec command_group(pos_integer(), pos_integer()) :: map()
  def command_group(fleet, targets) do
    org = TestFixtures.persist_org!()
    requester = TestFixtures.persist_user!(display_name: "Requester")
    approver = TestFixtures.persist_user!(display_name: "Approver")
    TestFixtures.grant_membership!(requester, org, role: :organization_admin)
    TestFixtures.grant_membership!(approver, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    model = ExactCommandAuthoringFixtures.activate!(org.organization_id, mission.mission_id)

    crafts =
      for i <- 1..fleet do
        craft = TestFixtures.persist_spacecraft!(mission, display_name: "SC-#{i}", scid: i)

        endpoint =
          CommandAuthoringFixtures.target!(org.organization_id, mission.mission_id, %{
            spacecraft_id: craft.spacecraft_id,
            source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(craft.spacecraft_id)
          })

        {craft.spacecraft_id, endpoint.source_endpoint_id}
      end

    # One provider and listen port for all passes: a context per pass takes a port from the
    # unique-integer counter, which wraps within a world of this size (ListenClaims refuses it).
    starts_at = DateTime.add(DateTime.utc_now(), 1_800)

    CommandGroupFixtures.commandable_passes!(
      org.organization_id,
      mission.mission_id,
      for({id, _endpoint} <- Enum.take(crafts, targets), do: {id, starts_at})
    )

    CommandGroupFixtures.pin_fleet!(%{
      mission: mission.mission_id,
      spacecraft: Enum.map(crafts, &elem(&1, 0))
    })

    %{
      base: "/api/v1/missions/#{mission.mission_id}",
      org: org,
      mission: mission,
      token: TestFixtures.member_session_token!(requester),
      conn: TestFixtures.member_conn(requester),
      requester: TestFixtures.member_conn(requester),
      approver: TestFixtures.member_conn(approver),
      body: body(Enum.take(crafts, targets), model.commands_by_name["SET_COUNTER"]),
      # One group body per target: groups that do not hold each other's targets.
      bodies:
        for(
          craft <- Enum.take(crafts, targets),
          do: body([craft], model.commands_by_name["SET_COUNTER"])
        )
    }
  end

  @doc """
  `command_group/2`'s mission (3 booked passes in the next hour, `fleet` spacecraft) with
  `history` flown passes behind it (R40): each a booking that ended days ago, a realized contact
  settled by a replay, and a pass result of an earlier provider. None is in a read's window: they
  are the mission's age, which a read of the next hours must not pay for. The world adds `scope`
  (the member's, for reads that take one) and `pass_ids` (the three booked passes).
  """
  @spec pass_world(pos_integer(), non_neg_integer()) :: map()
  def pass_world(fleet, history), do: build_pass_world(fleet, history)

  @doc """
  `pass_world/2` with `open` of the three booked passes carrying an open item (R84): a failed
  cancel at the provider (the `pass_release` source), which stays open until the pass ends.
  """
  @spec attention_pass_world(pos_integer(), non_neg_integer(), 0..3) :: map()
  def attention_pass_world(fleet, history, open) do
    world = build_pass_world(fleet, history)

    metadata =
      JsonDocument.wrap_value(%{
        "cancel_failure" => %{
          "outcome" => "refused",
          "recorded_at" => DateTime.to_iso8601(DateTime.utc_now())
        }
      })

    ids = Enum.take(world.pass_ids, open)

    Repo.update_all(
      from(row in ProviderReservationRow, where: row.provider_reservation_id in ^ids),
      set: [metadata: metadata, lifecycle_state: "confirmed"]
    )

    world
  end

  defp build_pass_world(fleet, history) do
    world = command_group(fleet, 3)
    org = world.org.organization_id
    mission = world.mission.mission_id
    [craft | _] = Directory.spacecraft(org, mission)

    insert_flown_passes(org, mission, craft.spacecraft_id, history)

    scope =
      world.conn
      |> get_conn("#{world.base}/counts")
      |> Map.fetch!(:assigns)
      |> Map.fetch!(:current_scope)

    ids =
      world.conn
      |> get_conn("#{world.base}/passes?limit=10")
      |> Map.fetch!(:resp_body)
      |> Phoenix.json_library().decode!()
      |> get_in(["data", "passes"])
      |> Enum.map(& &1["id"])

    world |> Map.put(:scope, scope) |> Map.put(:pass_ids, ids)
  end

  @doc """
  `pass_world(4, 0)` with `results` pass results inside the last day, one every ten minutes
  (R83, QA-4002): the span a pass review pages through.
  """
  @spec review_world(non_neg_integer()) :: map()
  def review_world(results) do
    world = pass_world(4, 0)
    org = world.org.organization_id
    mission = world.mission.mission_id
    [craft | _] = Directory.spacecraft(org, mission)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    rows =
      for i <- 1..results//1,
          do: %{
            provider_reservation_id: "result-review-#{mission}-#{i}",
            organization_id: org,
            mission_id: mission,
            provider_id: "provider-review",
            spacecraft_id: craft.spacecraft_id,
            planned_aos: NaiveDateTime.add(now, -i * 600 - 3_600),
            planned_los: NaiveDateTime.add(now, -i * 600 - 3_000),
            planned_seconds: 600,
            outcome: "realized",
            owner: "unknown",
            disputable: i == 1,
            observations: %{},
            result_document: %{},
            provider_reported_at: now,
            inserted_at: now,
            updated_at: now
          }

    for chunk <- Enum.chunk_every(rows, 500),
        do: Repo.insert_all("contact_pass_results", chunk, prefix: "contacts")

    world
  end

  @doc """
  `pass_world(4, 0)` with one contact that failed to start for `listener_in_use` on
  "binding-held", the contact that held it, and `completed` other completed contacts on other
  bindings (R83, QA-4001): the mission's age, which finding the holder must not pay for.
  """
  @spec listener_world(non_neg_integer()) :: map()
  def listener_world(completed) do
    world = pass_world(4, 0)
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    contact = fn id, state, binding, metadata, at ->
      %{
        scheduled_contact_id: "scheduled-listener-#{mission}-#{id}",
        realized_contact_id: "realized-listener-#{mission}-#{id}",
        mission_id: mission,
        organization_id: org,
        clock_mode: "live",
        lifecycle_state: state,
        path_documents:
          JsonDocument.wrap_items([
            %{
              direction: :downlink,
              provider_bindings: [%{provider_binding_id: binding, adapter_key: :tcp_socket}]
            }
          ]),
        realized_at: NaiveDateTime.add(now, -at),
        metadata: JsonDocument.wrap_value(metadata),
        inserted_at: now
      }
    end

    failed = %{
      "start_failure" => %{"reason" => "listener_in_use", "provider_binding_id" => "binding-held"}
    }

    rows =
      [
        contact.("failed", "defined", "binding-held", failed, 0),
        contact.("holder", "active", "binding-held", %{}, 600)
      ] ++
        for(
          i <- 1..completed//1,
          do: contact.("done-#{i}", "completed", "binding-other-#{i}", %{}, 3_600 + i)
        )

    for chunk <- Enum.chunk_every(rows, 500),
        do: Repo.insert_all("realized_contacts", chunk, prefix: "contacts")

    world
  end

  defp get_conn(conn, path), do: Phoenix.ConnTest.dispatch(conn, CadenceWeb.Endpoint, :get, path)

  defp insert_flown_passes(_org, _mission, _craft, 0), do: :ok

  defp insert_flown_passes(org, mission, craft, count) do
    ended = DateTime.add(DateTime.utc_now(), -5 * 86_400)

    CommandGroupFixtures.commandable_passes!(
      org,
      mission,
      for(i <- 1..count, do: {craft, DateTime.add(ended, -i * 900)})
    )

    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    replayed = now |> NaiveDateTime.add(-86_400) |> NaiveDateTime.to_iso8601()

    settled =
      JsonDocument.wrap_value(%{
        "settlement" => %{"state" => "settled", "replayed_at" => replayed <> "Z"}
      })

    contacts =
      for i <- 1..count,
          do: %{
            realized_contact_id: "realized-history-#{mission}-#{i}",
            mission_id: mission,
            organization_id: org,
            clock_mode: "live",
            lifecycle_state: "completed",
            metadata: settled,
            inserted_at: now
          }

    results =
      for i <- 1..count,
          do: %{
            provider_reservation_id: "result-history-#{mission}-#{i}",
            organization_id: org,
            mission_id: mission,
            provider_id: "provider-history",
            spacecraft_id: craft,
            planned_aos: NaiveDateTime.add(now, -5 * 86_400 - i * 900),
            planned_los: NaiveDateTime.add(now, -5 * 86_400 - i * 900 + 600),
            planned_seconds: 600,
            outcome: "realized",
            owner: "unknown",
            disputable: false,
            observations: %{},
            result_document: %{},
            provider_reported_at: now,
            inserted_at: now,
            updated_at: now
          }

    for chunk <- Enum.chunk_every(contacts, 500),
        do: Repo.insert_all("realized_contacts", chunk, prefix: "contacts")

    for chunk <- Enum.chunk_every(results, 500),
        do: Repo.insert_all("contact_pass_results", chunk, prefix: "contacts")

    :ok
  end

  defp body(crafts, command_id) do
    %{
      "title" => "Load shed",
      "log_entry" => "Reset",
      "targets" =>
        Enum.map(crafts, fn {id, endpoint} ->
          %{"spacecraft_id" => id, "source_endpoint_id" => endpoint}
        end),
      "commands" => [
        %{"command_id" => command_id, "argument_values_json" => Jason.encode!(%{"amount" => 2})}
      ]
    }
  end

  @dashboard_fixture Path.expand(
                       "../../../cadence_workspace/test/fixtures/dashboards/time_series_with_limits.v1.json",
                       __DIR__
                     )

  @doc """
  Persists a dashboard of `world.widgets` time-series widgets (with the limits, events and quality
  overlays) in the world's mission and returns its document. A caller that shows it needs the
  persisted data source registry (`DataSources.ensure_default_managed_sources!/0` and
  `persisted?: true`), as a running deployment has it.
  """
  @spec dashboard(map()) :: struct()
  def dashboard(world) do
    base = DocumentCodec.load!(@dashboard_fixture)
    [placement] = base.placements

    placements =
      for n <- 1..world.widgets do
        widget = put_in(placement, [Access.key(:placement_id)], "placement_#{n}")
        update_in(widget, [Access.key(:layout)], &%{&1 | y: n * 4})
      end

    document = %{
      base
      | organization_id: world.org.organization_id,
        mission_id: world.mission.mission_id,
        dashboard_id: "dashboard-" <> Ecto.UUID.generate(),
        placements: placements
    }

    {:ok, document} = Documents.persist(world.org.organization_id, document)
    document
  end

  @doc """
  R91 (QA-2106): a mission with a configuration ledger of `entries` size. Revision 2 changes
  `entries` distinct profiles (the revision detail and compare shape); revisions 3 onward are
  `entries` edits of one profile (`world.history_entity`, the Profile History shape).
  """
  @spec revision_world(pos_integer()) :: map()
  def revision_world(entries) do
    world = mission(spacecraft: 1)
    org = world.org.organization_id
    mission_id = world.mission.mission_id
    actor = %{"kind" => "system", "id" => "r91", "name" => "R91"}

    write = fn summary, rows ->
      {:ok, _revision} =
        Repo.transaction(fn ->
          head = Ledger.lock_head(org, mission_id)

          attrs = %{
            kind: "change_set",
            applied_by: actor,
            submitted_by: actor,
            applied_at: DateTime.utc_now(),
            reason: summary,
            summary: summary
          }

          {:ok, revision} = Ledger.record(head, attrs, rows)
          revision
        end)
    end

    profile = fn id, n ->
      %{"display_name" => "Profile #{id}", "frame_parameters" => %{"frame_size" => 900 + n}}
    end

    write.(
      "r91 rollout",
      for(
        i <- 1..entries,
        do: %{
          kind: "spacecraft_profile",
          entity_id: "r91-profile-#{i}",
          op: :create,
          previous: nil,
          proposed: profile.("r91-profile-#{i}", i)
        }
      )
    )

    for i <- 1..entries do
      write.("r91 edit #{i}", [
        %{
          kind: "spacecraft_profile",
          entity_id: "r91-history",
          op: if(i == 1, do: :create, else: :update),
          previous: if(i == 1, do: nil, else: profile.("r91-history", i - 1)),
          proposed: profile.("r91-history", i)
        }
      ])
    end

    Map.merge(world, %{history_entity: "r91-history", entries: entries})
  end
end
