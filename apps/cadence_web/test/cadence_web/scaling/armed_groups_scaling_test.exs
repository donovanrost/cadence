defmodule CadenceWeb.Scaling.ArmedGroupsScalingTest do
  @moduledoc """
  The groups armed or queued for one spacecraft are read as a page and a count, never whole
  (QA-13501, R135): the group read's contact half (`armed_group_ids` and `armed_group_count`) and
  the `uplink_blocked` attention source (`command_group_ids` and `command_group_count`).

  One mission, one spacecraft; the two worlds are the same mission at 4 and at 40 groups (the
  measured run grows it to the size it is asked for). The release bound is lowered to 5 so the
  larger world is past it: statements are equal and the rows grow by the page, not by the groups.
  """
  use CadenceWeb.ScalingCase, async: false

  import Cadence.GroupReleaseFixtures

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.Queue.Groups.GroupStore
  alias Cadence.Commanding.UplinkBlockedAttention
  alias Cadence.Contacts.UplinkReadiness
  alias Cadence.Platform.Organizations
  alias CadenceWeb.TestFixtures

  @base "/api/v1/missions/#{mission()}"

  setup_all do
    previous = Application.get_env(:cadence_commanding, :max_release_groups)
    Application.put_env(:cadence_commanding, :max_release_groups, 5)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_commanding, :max_release_groups, previous),
        else: Application.delete_env(:cadence_commanding, :max_release_groups)
    end)

    Cadence.DataCase.persist_mission_scope(org(), mission())
    alpha = persist_target!("alpha", 0)
    model = import_noop_model!()
    {:ok, organization} = Organizations.fetch_organization(org())
    user = TestFixtures.persist_user!(display_name: "Mira K.")
    TestFixtures.grant_membership!(user, organization, role: :organization_admin)

    contact = uplink_contact!(alpha)
    table = :"armed_groups_scaling_#{System.unique_integer([:positive])}"
    UplinkReadiness.create_table(table)

    world = %{
      alpha: alpha,
      model: model,
      conn: TestFixtures.member_conn(user),
      contact: contact,
      table: table,
      groups: []
    }

    %{state: :counters.new(1, []), world: world, worlds: Scaling.worlds(&%{n: &1})}
  end

  # Grows the mission to `n` armed groups on the spacecraft (never shrinks it); returns the ids.
  defp grow!(ctx, n) do
    key = {__MODULE__, :groups}
    have = Process.get(key) || :persistent_term.get(key, [])

    ids =
      Enum.reduce(length(have)..(n - 1)//1, have, fn _i, acc ->
        group = armed_group!(ctx.world, [ctx.world.alpha])
        [with_targets!(group).id | acc]
      end)

    :persistent_term.put(key, ids)
    ids
  end

  defp with_targets!(%{id: id} = group) do
    {:ok, %CommandGroup{} = stored} = GroupStore.fetch(org(), mission(), id)

    targets =
      org()
      |> GroupStore.members(mission(), id)
      |> Enum.uniq_by(& &1.group_slot.target_index)
      |> Enum.map(fn member ->
        name = String.replace_prefix(member.source_endpoint_ref, "source-endpoint-", "")

        %{
          "index" => member.group_slot.target_index,
          "spacecraft_id" => "spacecraft-" <> name,
          "source_endpoint_id" => member.source_endpoint_ref,
          "name" => name
        }
      end)

    {:ok, _} = GroupStore.update_group(%CommandGroup{stored | targets: targets})
    group
  end

  test "the group read's armed groups and the uplink_blocked source are a page and a count",
       ctx do
    now = DateTime.utc_now()

    pass = %{
      organization_id: org(),
      mission_id: mission(),
      scheduled_contact_id: "contact-live",
      provider_reservation_id: "reservation-live",
      provider_contact_ref: "provider-contact-live",
      provider_id: "provider-1",
      spacecraft_id: "spacecraft-alpha",
      ground_station_ref: "earendil-kiruna",
      starts_at: DateTime.add(now, -60),
      ends_at: DateTime.add(now, 540)
    }

    key = {mission(), "realized-1", "uplink-path", "gateway"}

    UplinkReadiness.record(
      ctx.world.table,
      key,
      pass,
      :blocked,
      :protocol_state_restore_required,
      now
    )

    # The two reads are measured together at each size: the world only grows, so each is
    # measured at 4 and then at 40 groups.
    Scaling.assert_scales(
      ctx.worlds,
      [endpoint: "armed groups: group read + uplink_blocked source", quantity: :queued_groups],
      fn %{n: n} ->
        [first | _] = grow!(ctx, n)

        %{private: %{cadence_request_cost: read}} =
          get(ctx.world.conn, @base <> "/command-groups/#{first}")

        source =
          Scaling.block(fn -> UplinkBlockedAttention.items(org(), mission(), ctx.world.table) end)

        add(read, source)
      end
    )

    assert [%{command_group_ids: ids, command_group_count: 40}] =
             UplinkBlockedAttention.items(org(), mission(), ctx.world.table)

    assert length(ids) == 10

    data =
      ctx.world.conn
      |> get(@base <> "/command-groups/#{hd(grow!(ctx, 40))}")
      |> json_response(200)

    assert %{"armed_group_count" => 40, "armed_group_ids" => armed} =
             data["data"]["uplink"]["contact"]

    assert length(armed) == 5
  end

  defp add(a, b) do
    %{
      queries: a.queries + b.queries,
      rows: a.rows + b.rows,
      unstable: false,
      statements: Map.merge(a.statements, b.statements, fn _k, x, y -> x + y end),
      statement_rows: Map.merge(a.statement_rows, b.statement_rows, fn _k, x, y -> x + y end)
    }
  end
end
