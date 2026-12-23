defmodule Cadence.GroundNetwork.Comms.TransportBatchTest do
  @moduledoc """
  QA-13401 (R136): a run of transport ops is checked and written together. The verdicts, the rows
  and the claims are the ones the ops give one by one, so these tests were written against the
  one-by-one path first (they pass on it) and stay the oracle for the batched one: an op sees what
  the ones before it in the run wrote; a port an op frees can be taken by a later op; a claim held
  by another mission or a profile refuses the op; the run's rows are versioned.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures
  import Cadence.ReadyProviderFixtures

  alias Cadence.Fleet.ChangeSets.Pipeline
  alias Cadence.GroundNetwork.Comms.ListenClaims
  alias Cadence.GroundNetwork.Comms.{TransportArchives, TransportStore}
  alias Cadence.GroundNetwork.LinkProfiles.ProfileStore
  alias Cadence.Platform.Repo

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("tbatch")
    %{organization_id: org2, mission_id: other} = configuration_mission("tbatch-other")
    %{org: org, mission: mission, other_org: org2, other: other}
  end

  describe "ports claimed inside one run" do
    test "direct transports of one mission may share a port and a mode", ctx do
      port = port()

      result =
        run(ctx, [
          create(1, "t-a", listen("A", port)),
          create(2, "t-b", listen("B", port))
        ])

      assert result.errors == []
      assert [%{entity_id: "t-a"}, %{entity_id: "t-b"}] = result.entries
      assert {:ok, %{version: 1}} = fetch(ctx, "t-a")
      assert {:ok, %{version: 1}} = fetch(ctx, "t-b")
    end

    test "a second shared listener on the endpoint of the first is refused, the run goes on",
         ctx do
      provider = persist_ready_provider!(ctx.org, ctx.mission)
      free = port()

      result =
        run(ctx, [
          create(1, "t-a", provider_doc(provider, "A")),
          create(2, "t-b", provider_doc(provider, "B")),
          create(3, "t-c", listen("C", free))
        ])

      assert [
               %{
                 entity_id: "t-b",
                 errors: [%{path: "configuration.listener", code: :shared_listener_requires_mtls}]
               }
             ] = result.errors

      assert Enum.map(result.entries, & &1.entity_id) == ["t-a", "t-c"]
      assert {:ok, _} = fetch(ctx, "t-a")
      assert {:error, :transport_not_found} = fetch(ctx, "t-b")
      assert {:ok, _} = fetch(ctx, "t-c")
    end

    test "a shared listener on a direct endpoint is refused", ctx do
      provider = persist_ready_provider!(ctx.org, ctx.mission)

      direct_first =
        run(ctx, [
          create(1, "t-d", listen("D", 5100, "127.0.0.1")),
          create(2, "t-p", provider_doc(provider, "P"))
        ])

      assert [
               %{
                 entity_id: "t-p",
                 errors: [
                   %{path: "configuration.listener", code: :listen_endpoint_listener_mismatch}
                 ]
               }
             ] = direct_first.errors
    end

    test "a direct listener on a shared endpoint is refused", ctx do
      provider = persist_ready_provider!(ctx.org, ctx.mission)

      reversed =
        run(ctx, [
          create(1, "t-q", provider_doc(provider, "Q")),
          create(2, "t-e", listen("E", 5100, "127.0.0.1"))
        ])

      assert [
               %{
                 entity_id: "t-e",
                 errors: [
                   %{path: "configuration.listener", code: :listen_endpoint_listener_mismatch}
                 ]
               }
             ] = reversed.errors
    end
  end

  describe "a port an op frees" do
    test "archiving a transport frees its shared endpoint for a later op, not an earlier one",
         ctx do
      provider = persist_ready_provider!(ctx.org, ctx.mission)
      assert run(ctx, [create(1, "t-a", provider_doc(provider, "A"))]).errors == []

      later = run(ctx, [delete(1, "t-a"), create(2, "t-b", provider_doc(provider, "B"))])
      assert later.errors == []
      assert {:error, :transport_not_found} = fetch(ctx, "t-a")
      assert {:ok, _} = fetch(ctx, "t-b")

      earlier = run(ctx, [create(1, "t-c", provider_doc(provider, "C")), delete(2, "t-b")])

      assert [
               %{
                 entity_id: "t-c",
                 errors: [%{path: "configuration.listener", code: :shared_listener_requires_mtls}]
               }
             ] = earlier.errors
    end

    test "an update that moves a port off lets another mission take the old port (QA-13601)",
         ctx do
      old = port()
      new = port()
      assert run(ctx, [create(1, "t-a", listen("A", old))]).errors == []

      # Another mission is refused while the transport listens there ...
      refused = run(ctx, [create(1, "t-y", listen("Y", old))], mission: :other)
      assert [%{errors: [%{path: "configuration.port"}]}] = refused.errors

      # ... and takes the port once an update moved the transport off it.
      moved = update(1, "t-a", "configuration", listen("A", new)["configuration"])
      assert run(ctx, [moved]).errors == []
      assert {:ok, %{version: 2}} = fetch(ctx, "t-a")

      assert run(ctx, [create(1, "t-y", listen("Y", old))], mission: :other).errors == []
    end
  end

  describe "claims held by other missions" do
    test "another mission's transport on the port refuses the op, naming no mission", ctx do
      port = port()
      assert run(ctx, [create(1, "t-o", listen("Other", port))], mission: :other).errors == []
      free = port()

      result =
        run(ctx, [
          create(1, "t-a", listen("A", port)),
          create(2, "t-b", listen("B", free)),
          create(3, "t-c", listen("C", port, "127.0.0.1"))
        ])

      message = ListenClaims.message()

      assert [
               %{entity_id: "t-a", errors: [%{path: "configuration.port", message: ^message}]},
               %{entity_id: "t-c", errors: [%{path: "configuration.port", message: ^message}]}
             ] = result.errors

      assert Enum.map(result.entries, & &1.entity_id) == ["t-b"]
    end

    test "another mission's profile on the port refuses the op", ctx do
      port = port()
      assert {:ok, _} = persist_profile(ctx.other_org, ctx.other, port)

      result = run(ctx, [create(1, "t-a", listen("A", port))])

      assert [%{entity_id: "t-a", errors: [%{path: "configuration.port"}]}] = result.errors
      assert {:error, :transport_not_found} = fetch(ctx, "t-a")
    end

    test "an update to a claimed port is refused and keeps the stored version", ctx do
      port = port()
      assert run(ctx, [create(1, "t-o", listen("Other", port))], mission: :other).errors == []
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []

      result = run(ctx, [update(1, "t-a", "configuration", listen("A", port)["configuration"])])

      assert [%{entity_id: "t-a", errors: [%{path: "configuration.port"}]}] = result.errors
      assert {:ok, %{version: 1}} = fetch(ctx, "t-a")
    end
  end

  describe "versioned rows and the materialized profile" do
    test "create, rename and archive write v1, v2 and an archived v3, each with its profile",
         ctx do
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []
      assert {:ok, %{version: 1, materialized_provider_profile_id: first}} = fetch(ctx, "t-a")
      assert is_binary(first)

      assert run(ctx, [update(1, "t-a", "display_name", "A2")]).errors == []

      assert {:ok, %{version: 2, display_name: "A2", materialized_provider_profile_id: second}} =
               fetch(ctx, "t-a")

      assert is_binary(second) and second != first

      assert run(ctx, [delete(1, "t-a")]).errors == []
      assert {:error, :transport_not_found} = fetch(ctx, "t-a")

      assert [%{version: 3, lifecycle_state: :archived}, %{version: 2}, %{version: 1}] =
               TransportStore.list_transport_versions(ctx.org, ctx.mission, "t-a")

      # The archive retires the profile the transport held.
      assert {:error, :contact_provider_profile_not_found} =
               ProfileStore.fetch_provider_profile(ctx.org, ctx.mission, second)
    end

    test "an archive copies the previous row and a retired profile its latest one (QA-MS3b03)",
         ctx do
      assert run(ctx, [
               create(1, "t-a", listen("A", port())),
               create(2, "t-b", listen("B", port()))
             ]).errors ==
               []

      before_a = transport_row(ctx, "t-a", 1)
      before_b = transport_row(ctx, "t-b", 1)
      profile_a = before_a.materialized_provider_profile_id
      profile_before = profile_row(ctx, profile_a, 1)

      # An archive and an edit in one run: the written transports come back in the run's order.
      result = run(ctx, [delete(1, "t-a"), update(2, "t-b", "display_name", "B2")])
      assert result.errors == []

      assert Enum.map(result.entries, &{&1.entity_id, &1.op}) == [
               {"t-a", :delete},
               {"t-b", :update}
             ]

      archived = transport_row(ctx, "t-a", 2)
      assert archived.lifecycle_state == "archived"

      assert Map.drop(archived, [:version, :lifecycle_state, :metadata, :inserted_at]) ==
               Map.drop(before_a, [:version, :lifecycle_state, :metadata, :inserted_at])

      assert %{"value" => %{"archived_at" => at}} = archived.metadata
      assert {:ok, %DateTime{}, 0} = DateTime.from_iso8601(at)
      assert archived.metadata["value"] |> Map.delete("archived_at") == before_a.metadata["value"]

      tombstone = profile_row(ctx, profile_a, 2)
      assert tombstone.lifecycle_state == "deleted"

      assert Map.drop(tombstone, [:version, :lifecycle_state, :metadata, :inserted_at]) ==
               Map.drop(profile_before, [:version, :lifecycle_state, :metadata, :inserted_at])

      assert %{"value" => %{"deleted_at" => deleted_at}} = tombstone.metadata
      assert {:ok, %DateTime{}, 0} = DateTime.from_iso8601(deleted_at)

      assert tombstone.metadata["value"] |> Map.delete("deleted_at") ==
               profile_before.metadata["value"]

      # The edited transport kept its profile (the old version's), and the archive did not touch it.
      assert transport_row(ctx, "t-b", 2).display_name == "B2"
      assert profile_row(ctx, before_b.materialized_provider_profile_id, 2) == nil
    end

    test "an archive of a version that is no longer the latest writes nothing", ctx do
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []
      {:ok, current} = fetch(ctx, "t-a")
      archived = TransportStore.archived_version(current)

      assert :ok = TransportArchives.insert(ctx.org, ctx.mission, [archived])

      assert {:error, :transport_changed} =
               TransportArchives.insert(ctx.org, ctx.mission, [archived])

      assert {:error, :transport_changed} =
               TransportArchives.insert(ctx.org, ctx.other, [archived])
    end

    test "a version that already exists is refused", ctx do
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []
      {:ok, current} = fetch(ctx, "t-a")
      fresh = %{current | transport_id: "t-fresh", version: 1}

      assert {:error, :transport_changed} = TransportStore.insert_versions([fresh, current])
    end

    test "a profile materialized from another transport is not retired", ctx do
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []
      {:ok, %{materialized_provider_profile_id: profile}} = fetch(ctx, "t-a")

      assert :ok = ProfileStore.retire_materialized(ctx.org, ctx.mission, %{profile => "t-other"})
      assert profile_row(ctx, profile, 2) == nil
      assert :ok = ProfileStore.retire_materialized(ctx.org, ctx.mission, %{profile => "t-a"})
      assert %{lifecycle_state: "deleted"} = profile_row(ctx, profile, 2)
      # Already deleted: nothing more to retire.
      assert :ok = ProfileStore.retire_materialized(ctx.org, ctx.mission, %{profile => "t-a"})
      assert profile_row(ctx, profile, 3) == nil
    end

    test "an entity edited twice in one run sees its own first edit", ctx do
      assert run(ctx, [create(1, "t-a", listen("A", port()))]).errors == []

      result =
        run(ctx, [
          update(1, "t-a", "display_name", "First"),
          update(2, "t-a", "display_name", "Second")
        ])

      assert result.errors == []
      assert {:ok, %{version: 3, display_name: "Second"}} = fetch(ctx, "t-a")
    end

    test "a run of creates, edits and archives is written as the ops say", ctx do
      assert run(ctx, [
               create(1, "t-a", listen("A", port())),
               create(2, "t-b", listen("B", port())),
               create(3, "t-c", listen("C", port()))
             ]).errors == []

      result =
        run(ctx, [
          create(1, "t-d", listen("D", port())),
          update(2, "t-a", "display_name", "A renamed"),
          delete(3, "t-b")
        ])

      assert result.errors == []

      assert Enum.map(result.entries, &{&1.entity_id, &1.op}) == [
               {"t-d", :create},
               {"t-a", :update},
               {"t-b", :delete}
             ]

      assert {:ok, %{version: 1}} = fetch(ctx, "t-d")
      assert {:ok, %{version: 2, display_name: "A renamed"}} = fetch(ctx, "t-a")
      assert {:error, :transport_not_found} = fetch(ctx, "t-b")
      assert {:ok, %{version: 1}} = fetch(ctx, "t-c")
    end

    test "a provider-managed run stores the derived configuration and one profile each", ctx do
      provider = persist_ready_provider!(ctx.org, ctx.mission)
      assert run(ctx, [create(1, "t-p", provider_doc(provider, "P"))]).errors == []

      assert {:ok, stored} = fetch(ctx, "t-p")
      assert stored.origin == :provider_managed
      assert stored.configuration["port"] == 5100

      assert {:ok, profile} =
               ProfileStore.fetch_provider_profile(
                 ctx.org,
                 ctx.mission,
                 stored.materialized_provider_profile_id
               )

      assert profile.metadata["materialized_from_transport_id"] == "t-p"
      assert profile.configuration["port"] == 5100
    end
  end

  describe "refusals before the store" do
    test "a ground station that is not there is refused on its field", ctx do
      doc = Map.put(listen("A", port()), "ground_station_id", "no-such-station")
      result = run(ctx, [create(1, "t-a", doc)])
      assert [%{errors: [%{path: "ground_station_id"}]}] = result.errors
    end

    test "an unknown provider is refused on the provider field", ctx do
      doc = %{
        "display_name" => "P",
        "origin" => "provider_managed",
        "mission_provider_id" => "no-such-provider",
        "mission_provider_version" => 1,
        "service_profile_ref" => %{"id" => "s", "version" => 1},
        "delivery_profile_ref" => %{"id" => "d", "version" => 1}
      }

      assert [%{errors: [%{path: "mission_provider_id"}]}] =
               run(ctx, [create(1, "t-p", doc)]).errors
    end

    test "settings that do not normalize are refused on the configuration", ctx do
      doc = put_in(listen("A", port())["configuration"]["port"], "not-a-port")
      assert [%{errors: [%{path: "configuration"}]}] = run(ctx, [create(1, "t-a", doc)]).errors
    end
  end

  # Ops as the pipeline takes them (the stage's `Ops` shape), run in the test's transaction.
  defp run(ctx, ops, opts \\ []) do
    {org, mission} =
      case Keyword.get(opts, :mission) do
        :other -> {ctx.other_org, ctx.other}
        nil -> {ctx.org, ctx.mission}
      end

    Pipeline.run(org, mission, 1, ops)
  end

  defp create(i, id, document), do: op(i, "create", id, %{"document" => document})

  defp update(i, id, path, value),
    do: op(i, "update", id, %{"changes" => [%{"path" => path, "value" => value}]})

  defp delete(i, id), do: op(i, "delete", id, %{})

  defp op(i, action, id, payload) do
    %{
      op_id: "op-#{i}-#{id}",
      change_id: "change-#{i}-#{id}",
      kind: "transport",
      entity_id: id,
      action: action,
      payload: payload,
      base: %{},
      touched_paths: []
    }
  end

  defp transport_row(ctx, id, version) do
    columns =
      ~w(transport_id organization_id mission_id version lifecycle_state display_name origin
      transport_kind direction_capability adapter_key configuration ground_station_id
      mission_provider_id mission_provider_version service_profile_ref delivery_profile_ref
      provider_configuration_snapshot materialized_provider_profile_id metadata inserted_at)

    row(
      "ground_network.comms_transports",
      columns,
      "transport_id = $1 AND version = $2 AND mission_id = $3",
      [id, version, ctx.mission]
    )
  end

  defp profile_row(ctx, id, version) do
    columns =
      ~w(provider_profile_id organization_id mission_id version lifecycle_state adapter_key
      configuration metadata inserted_at)

    row(
      "ground_network.contact_provider_profiles",
      columns,
      "provider_profile_id = $1 AND version = $2 AND mission_id = $3",
      [id, version, ctx.mission]
    )
  end

  defp row(table, columns, where, params) do
    sql = "SELECT #{Enum.join(columns, ", ")} FROM #{table} WHERE #{where}"

    case Repo.query!(sql, params) do
      %{rows: []} -> nil
      %{rows: [values]} -> columns |> Enum.map(&String.to_atom/1) |> Enum.zip(values) |> Map.new()
    end
  end

  defp fetch(ctx, id), do: TransportStore.fetch_transport(ctx.org, ctx.mission, id)

  # A listen port no other test uses (the port locks are global).
  defp port, do: 20_000 + rem(System.unique_integer([:positive]), 30_000)

  defp listen(name, port, host \\ "0.0.0.0") do
    %{
      "display_name" => name,
      "origin" => "direct",
      "transport_kind" => "tcp_socket",
      "metadata" => %{},
      "configuration" => %{
        "mode" => "listen",
        "expected_peer_addresses" => ["127.0.0.1/32"],
        "direction_capability" => "inbound",
        "host" => host,
        "port" => port,
        "framing_mode" => "raw",
        "tls_enabled" => "false"
      }
    }
  end

  defp provider_doc(provider, name),
    do: %{
      "display_name" => name,
      "origin" => "provider_managed",
      "transport_kind" => "tcp_socket",
      "metadata" => %{},
      "configuration" => %{"listener" => "shared"},
      "mission_provider_id" => provider.provider_id,
      "mission_provider_version" => provider.version,
      "service_profile_ref" => %{"id" => "service-downlink", "version" => 3},
      "delivery_profile_ref" => %{"id" => "delivery-cadence", "version" => 7}
    }

  defp persist_profile(org, mission, port) do
    alias Cadence.GroundNetwork.LinkProfiles.Contracts.ProviderProfile

    ProfileStore.persist_provider_profile(
      org,
      ProviderProfile.new(%{
        mission_id: mission,
        adapter_key: :tcp_socket,
        configuration: %{
          "mode" => "listen",
          "host" => "0.0.0.0",
          "port" => port,
          "direction" => "downlink",
          "expected_peer_addresses" => ["127.0.0.1/32"]
        }
      })
    )
  end
end
