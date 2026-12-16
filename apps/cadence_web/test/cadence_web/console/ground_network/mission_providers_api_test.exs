defmodule CadenceWeb.Console.GroundNetwork.MissionProvidersAPITest do
  @moduledoc "L12 mission providers: options, create, validate, sync, archive (setup.md §L12)."
  use CadenceWeb.ConnCase, async: false

  @moduletag :capture_log

  import Cadence.ReadyProviderFixtures

  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.DeliveryCredentialFixtures
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.Comms.TransportStore
  alias Cadence.GroundNetwork.LinkProfiles
  alias Cadence.GroundNetwork.{ProviderAccountGrants, ProviderAccounts, ProviderCredentials}
  alias Cadence.GroundNetwork.ProviderAudit
  alias Cadence.GroundNetwork.Providers, as: ControlProviders
  alias Cadence.GroundNetwork.Providers.Contracts.ProviderError
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Auth.ServiceIdentity
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.TestSupport.FakeProviderClient
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!()
    member = TestFixtures.persist_user!()
    admin_membership = TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    TestFixtures.grant_membership!(member, org, role: :member)
    mission = TestFixtures.persist_mission!(org)

    {:ok, _credential} =
      ProviderCredentials.create(
        org.organization_id,
        "pa-l12",
        %{
          provider_credential_ref: "provider-credential-l12",
          backend_type: :external,
          backend_key: "providers/l12"
        },
        manage_backend?: false
      )

    {:ok, _account, _version} =
      ProviderAccounts.create_for_system(
        org.organization_id,
        %{
          provider_account_id: "pa-l12",
          display_name: "Simulator Account",
          provider_type: :simulator,
          base_url: "http://simulator.test",
          environment_ref: "run-alpha",
          credential_ref: "provider-credential-l12",
          guardrails: %{"allowed_stations" => ["station-alpha", "station-beta"]}
        },
        %{"kind" => "system", "id" => "test"},
        validate_credential?: false
      )

    scope =
      Scope.new(%{
        user: admin,
        organization_id: org.organization_id,
        organization_membership: admin_membership
      })

    {:ok, grant} = ProviderAccountGrants.grant(scope, mission.mission_id, "pa-l12", %{})
    set_call_opts([])

    %{
      admin: admin,
      member: member,
      scope: scope,
      grant: grant,
      mission_id: mission.mission_id,
      base: "/api/v1/missions/#{mission.mission_id}/providers"
    }
  end

  defp set_call_opts(extra) do
    original = Application.fetch_env(:cadence_web, :mission_provider_call_opts)

    Application.put_env(
      :cadence_web,
      :mission_provider_call_opts,
      [
        client: FakeProviderClient,
        credential_resolver: {FakeProviderClient, :resolve_credential}
      ] ++ extra
    )

    on_exit(fn ->
      case original do
        {:ok, opts} -> Application.put_env(:cadence_web, :mission_provider_call_opts, opts)
        :error -> Application.delete_env(:cadence_web, :mission_provider_call_opts)
      end
    end)
  end

  defp admin(c), do: TestFixtures.member_conn(c.admin)

  defp create!(c) do
    c
    |> admin()
    |> post(c.base, %{
      "grant_id" => c.grant.provider_account_grant_id,
      "display_name" => "Simulator",
      "policy_mode" => "approval_required",
      "permitted_resource_refs" => ["station-alpha"]
    })
    |> json_response(201)
    |> get_in(["data", "provider"])
  end

  test "issues, rotates and terminally revokes a fingerprint under the same binding reference",
       c do
    provider = ready_binding_provider!(c)
    binding = ready_binding!(c, provider)
    delivery_issuer!()
    path = delivery_path(c, provider, binding)
    issue = %{"reason" => "initial_enrollment", "csr_pem" => DeliveryCredentialFixtures.csr()}

    assert %{
             "data" => %{
               "certificate_pem" => "-----BEGIN CERTIFICATE-----" <> _,
               "credential" => credential
             }
           } =
             c |> admin() |> post(path <> "/issue", issue) |> json_response(201)

    ref = credential["credential_ref"]

    assert [%{"state" => "current", "generation" => 1, "fingerprint" => first}] =
             credential["generations"]

    first_expiry = DateTime.utc_now() |> DateTime.add(30, :minute) |> DateTime.truncate(:second)

    Repo.query!(
      "UPDATE ground_network.provider_delivery_certificate_generations SET expires_at = $1 WHERE fingerprint = $2",
      [DateTime.to_naive(first_expiry), first]
    )

    rotate = %{
      "reason" => "scheduled_rotation",
      "csr_pem" => DeliveryCredentialFixtures.csr(),
      "expected_generation" => 1
    }

    assert %{
             "data" => %{
               "credential" => %{"credential_ref" => ^ref, "generations" => generations}
             }
           } =
             c |> admin() |> post(path <> "/rotate", rotate) |> json_response(200)

    assert [
             %{"state" => "current", "generation" => 2, "fingerprint" => current},
             %{
               "state" => "previous",
               "generation" => 1,
               "fingerprint" => ^first,
               "overlap_ends_at" => overlap
             }
           ] = generations

    assert {:ok, cutoff, 0} = DateTime.from_iso8601(overlap)
    assert DateTime.compare(cutoff, first_expiry) == :eq
    assert c |> admin() |> post(path <> "/rotate", rotate) |> json_response(409)

    revoke = %{"reason" => "suspected_compromise", "fingerprint" => current}

    for {params, reason} <- [
          {Map.put(revoke, "keep_previous", true), "invalid_delivery_revocation_target"},
          {%{revoke | "reason" => "initial_enrollment"}, "invalid_delivery_credential_reason"}
        ] do
      assert %{"error" => %{"details" => %{"reason" => ^reason}}} =
               c |> admin() |> post(path <> "/revoke", params) |> json_response(422)
    end

    assert %{"data" => %{"generations" => ^generations}} =
             c |> admin() |> get(path) |> json_response(200)

    assert %{"data" => %{"generations" => revoked}} =
             c |> admin() |> post(path <> "/revoke", revoke) |> json_response(200)

    assert Enum.all?(revoked, &(&1["state"] == "revoked"))
    assert List.first(revoked)["fingerprint"] == current

    assert c |> admin() |> post(path <> "/issue", issue) |> json_response(422)

    assert %{
             "data" => %{
               "credential" => %{
                 "credential_ref" => ^ref,
                 "generations" => [%{"state" => "current", "generation" => 3} | _]
               }
             }
           } =
             c
             |> admin()
             |> post(
               path <> "/issue",
               Map.put(issue, "csr_pem", DeliveryCredentialFixtures.csr())
             )
             |> json_response(201)

    assert %{"data" => %{"retired_at" => retired}} =
             c
             |> admin()
             |> post(path <> "/revoke", %{
               "reason" => "retired_binding",
               "target" => "binding"
             })
             |> json_response(200)

    assert is_binary(retired)
    assert c |> admin() |> post(path <> "/issue", issue) |> json_response(409)

    entries =
      ProviderAudit.list_entries(c.scope.organization_id,
        mission_id: c.mission_id,
        actions: [
          "provider_delivery_credential.issue",
          "provider_delivery_credential.rotate",
          "provider_delivery_credential.revoke"
        ]
      )

    assert length(entries) == 5

    assert Enum.all?(
             entries,
             &(&1.actor_document["id"] == c.admin.user_id and &1.credential_ref == ref)
           )

    refute inspect(entries) =~ "BEGIN CERTIFICATE"
  end

  test "only a live provider-managed transport can enroll through its owning provider", c do
    provider = ready_binding_provider!(c)
    other_provider = ready_binding_provider!(c)
    binding = ready_binding!(c, provider)
    archived = ready_binding!(c, provider)
    delivery_issuer!()

    assert {:ok, _} =
             TransportStore.archive_transport(c.scope.organization_id, c.mission_id, archived)

    direct = direct_binding!(c)
    issue = %{"reason" => "initial_enrollment", "csr_pem" => DeliveryCredentialFixtures.csr()}

    for {candidate, id} <- [
          {other_provider, binding},
          {provider, archived},
          {provider, direct},
          {provider, "uncreated-transport"}
        ] do
      path = delivery_path(c, candidate, id)

      assert %{"error" => %{"code" => "delivery_credential_not_found"}} =
               c |> admin() |> post(path <> "/issue", issue) |> json_response(404)
    end

    path = delivery_path(c, provider, binding)

    assert %{"error" => %{"details" => %{"reason" => "invalid_delivery_credential_reason"}}} =
             c
             |> admin()
             |> post(path <> "/issue", %{issue | "reason" => "suspected_compromise"})
             |> json_response(422)

    assert %{"data" => %{"credential" => %{"provider_binding_id" => ^binding}}} =
             c |> admin() |> post(path <> "/issue", issue) |> json_response(201)
  end

  test "compromise rotation retires both prior leaves in the same audited action", c do
    provider = ready_binding_provider!(c)
    path = delivery_path(c, provider, ready_binding!(c, provider))
    delivery_issuer!()
    issue = %{"reason" => "initial_enrollment", "csr_pem" => DeliveryCredentialFixtures.csr()}

    assert %{"data" => %{"credential" => %{"generations" => [%{"fingerprint" => first}]}}} =
             c |> admin() |> post(path <> "/issue", issue) |> json_response(201)

    rotate = %{
      "reason" => "scheduled_rotation",
      "csr_pem" => DeliveryCredentialFixtures.csr(),
      "expected_generation" => 1
    }

    assert %{"data" => %{"credential" => %{"generations" => [%{"fingerprint" => second} | _]}}} =
             c |> admin() |> post(path <> "/rotate", rotate) |> json_response(200)

    compromise = %{
      "reason" => "suspected_compromise",
      "csr_pem" => DeliveryCredentialFixtures.csr(),
      "expected_generation" => 2
    }

    assert %{
             "data" => %{
               "credential" => %{
                 "generations" => [
                   %{"state" => "current", "generation" => 3, "fingerprint" => third},
                   %{"state" => "revoked", "fingerprint" => ^second}
                 ]
               }
             }
           } = c |> admin() |> post(path <> "/rotate", compromise) |> json_response(200)

    assert %{rows: [["revoked"], ["revoked"]]} =
             Repo.query!(
               "SELECT state FROM ground_network.provider_delivery_certificate_generations WHERE fingerprint IN ($1, $2)",
               [first, second]
             )

    [entry] =
      ProviderAudit.list_entries(c.scope.organization_id,
        mission_id: c.mission_id,
        actions: ["provider_delivery_credential.rotate"],
        limit: 1
      )

    assert entry.decision_document["reason"] == "suspected_compromise"
    assert Enum.sort(entry.decision_document["fingerprints"]) == Enum.sort([first, second, third])
  end

  # #1105: any operator reads the credential (no key material); only an admin may write it.
  test "an operator reads the delivery credential; meta.permissions says who may write", c do
    provider = ready_binding_provider!(c)
    binding = ready_binding!(c, provider)
    delivery_issuer!()
    path = delivery_path(c, provider, binding)
    member = TestFixtures.member_conn(c.member)

    assert %{"data" => nil, "meta" => %{"permissions" => []}} =
             member |> get(path) |> json_response(200)

    assert %{"data" => nil, "meta" => %{"permissions" => ["delivery_credentials.manage"]}} =
             c |> admin() |> get(path) |> json_response(200)

    provider_id = provider.provider_id

    assert %{
             "delivery_auth" => "plaintext",
             "document" => %{
               "mission_provider_id" => ^provider_id,
               "mission_provider_version" => _,
               "service_profile_ref" => %{"id" => "service-downlink", "version" => 3},
               "delivery_profile_ref" => %{"id" => "delivery-cadence", "version" => 7}
             }
           } =
             c
             |> admin()
             |> get("/api/v1/missions/#{c.mission_id}/transports/#{binding}")
             |> json_response(200)
             |> Map.fetch!("data")

    issue = %{"reason" => "initial_enrollment", "csr_pem" => DeliveryCredentialFixtures.csr()}
    assert c |> admin() |> post(path <> "/issue", issue) |> json_response(201)

    assert %{
             "data" => %{
               "provider_binding_id" => ^binding,
               "generations" => [%{"generation" => 1}]
             },
             "meta" => %{"permissions" => []}
           } = member |> get(path) |> json_response(200)

    other_provider = ready_binding_provider!(c)

    for {candidate, id} <- [
          {other_provider, binding},
          {provider, direct_binding!(c)},
          {provider, "uncreated-transport"},
          {provider, "not an id"}
        ] do
      assert %{"error" => %{"code" => "delivery_credential_not_found"}} =
               member |> get(delivery_path(c, candidate, id)) |> json_response(404)
    end
  end

  test "delivery credential actions are scoped and person-session only", c do
    provider = ready_binding_provider!(c)
    binding = ready_binding!(c, provider)
    delivery_issuer!()
    path = delivery_path(c, provider, binding) <> "/issue"
    params = %{"reason" => "initial_enrollment", "csr_pem" => DeliveryCredentialFixtures.csr()}

    assert %{"error" => %{"code" => "invalid_csrf"}} =
             c
             |> admin()
             |> put_private(:plug_skip_csrf_protection, false)
             |> post(path, params)
             |> json_response(403)

    assert c.member |> TestFixtures.member_conn() |> post(path, params) |> json_response(403)

    assert {:ok, %{api_token: token}} =
             Auth.issue_service_identity(
               ServiceIdentity.new(%{
                 organization_id: c.scope.organization_id,
                 mission_id: c.mission_id,
                 display_name: "Provider automation",
                 capabilities: [:mission_admin]
               }),
               c.scope
             )

    assert %{"error" => %{"code" => "service_not_allowed"}} =
             build_conn()
             |> put_req_header("authorization", "Bearer " <> token)
             |> post(path, params)
             |> json_response(403)

    other = TestFixtures.persist_org!()
    outsider = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(outsider, other, role: :organization_admin)

    assert outsider |> TestFixtures.member_conn() |> post(path, params) |> json_response(404)
  end

  defp ready_binding_provider!(c) do
    persist_ready_provider!(c.scope.organization_id, c.mission_id, %{
      provider_account_id: c.grant.provider_account_id,
      provider_account_version: 1,
      provider_account_grant_id: c.grant.provider_account_grant_id,
      provider_account_grant_version: c.grant.version,
      credential_ref: "provider-credential-l12",
      base_url: "http://simulator.test",
      environment_ref: "run-alpha"
    })
  end

  defp ready_binding!(c, provider) do
    transport =
      Transport.new(%{
        mission_id: c.mission_id,
        display_name: "Provider downlink",
        origin: :provider_managed,
        mission_provider_id: provider.provider_id,
        mission_provider_version: provider.version,
        service_profile_ref: %{"id" => "service-downlink", "version" => 3},
        delivery_profile_ref: %{"id" => "delivery-cadence", "version" => 7}
      })

    {:ok, transport} = Transports.persist_transport(c.scope.organization_id, transport)
    transport.transport_id
  end

  defp direct_binding!(c) do
    transport =
      Transport.new(%{
        mission_id: c.mission_id,
        display_name: "Direct downlink",
        configuration: %{
          "mode" => "listen",
          "direction_capability" => "inbound",
          "host" => "127.0.0.1",
          "port" => 5101,
          "framing_mode" => "raw",
          "expected_peer_addresses" => ["127.0.0.1/32"]
        }
      })

    {:ok, transport} = Transports.persist_transport(c.scope.organization_id, transport)
    transport.transport_id
  end

  defp delivery_path(c, provider, binding),
    do: c.base <> "/#{provider.provider_id}/delivery-credentials/#{binding}"

  defp delivery_issuer! do
    previous = Application.get_env(:cadence_ground_network, :provider_delivery_issuer)

    Application.put_env(
      :cadence_ground_network,
      :provider_delivery_issuer,
      DeliveryCredentialFixtures.issuer_options()
    )

    on_exit(fn ->
      if previous do
        Application.put_env(:cadence_ground_network, :provider_delivery_issuer, previous)
      else
        Application.delete_env(:cadence_ground_network, :provider_delivery_issuer)
      end
    end)
  end

  test "options list the mission's grants; create binds one; the list has health and grant", c do
    assert %{"grants" => [option], "policy_modes" => [_, _], "deadline_behaviors" => [_, _]} =
             c |> admin() |> get(c.base <> "/options") |> json_response(200) |> Map.fetch!("data")

    assert %{"id" => _, "version" => 1, "account" => %{"id" => "pa-l12"}} = option

    provider = create!(c)

    assert %{
             "name" => "Simulator",
             "version" => 1,
             "policy_mode" => "approval_required",
             "grant" => %{"state" => "active", "version" => 1},
             "health" => %{"validate" => %{"status" => nil}, "sync" => %{"status" => nil}},
             # #968: no sync yet, so no declared orbit source, and nothing uploaded.
             "ephemeris" => %{
               "orbit_source" => nil,
               "uploaded" => 0,
               "failed" => 0,
               "pending" => 0,
               "not_ready" => 0,
               "lookup" => 0,
               "norad_id_missing" => 0
             }
           } = provider

    # The read sends exactly the documented ephemeris keys (setup.md), not_ready included.
    assert provider["ephemeris"] |> Map.keys() |> Enum.sort() ==
             ~w(failed lookup norad_id_missing not_ready orbit_source pending uploaded)

    assert %{"providers" => [%{"id" => id}], "permissions" => ["providers.manage"]} =
             c |> admin() |> get(c.base) |> json_response(200) |> Map.fetch!("data")

    assert id == provider["id"]

    assert %{"permissions" => []} =
             c.member
             |> TestFixtures.member_conn()
             |> get(c.base)
             |> json_response(200)
             |> Map.fetch!("data")

    assert c.member
           |> TestFixtures.member_conn()
           |> get(c.base <> "/options")
           |> json_response(403)
  end

  test "a policy without a mode lists as approval_required, never null", c do
    id = create!(c)["id"]

    Repo.query!(
      "UPDATE ground_network.mission_providers SET delivery_policy_document = delivery_policy_document #- '{value,mode}' WHERE provider_id = $1",
      [id]
    )

    assert %{rows: [[nil]]} =
             Repo.query!(
               "SELECT delivery_policy_document #> '{value,mode}' FROM ground_network.mission_providers WHERE provider_id = $1",
               [id]
             )

    assert %{"providers" => [%{"id" => ^id, "policy_mode" => "approval_required"}]} =
             c |> admin() |> get(c.base) |> json_response(200) |> Map.fetch!("data")
  end

  test "a direct binding (no account grant) lists account: null and grant: null", c do
    id = create!(c)["id"]

    Repo.query!(
      "UPDATE ground_network.mission_providers SET provider_account_id = NULL, provider_account_version = NULL, provider_account_grant_id = NULL, provider_account_grant_version = NULL WHERE provider_id = $1",
      [id]
    )

    assert %{"providers" => [%{"id" => ^id, "account" => nil, "grant" => nil}]} =
             c |> admin() |> get(c.base) |> json_response(200) |> Map.fetch!("data")
  end

  test "create refuses a stale or revoked grant and names bad fields", c do
    body = %{
      "grant_id" => c.grant.provider_account_grant_id,
      "display_name" => "Simulator",
      "policy_mode" => "approval_required"
    }

    assert %{"error" => %{"code" => "grant_changed", "details" => %{"version" => 1}}} =
             c
             |> admin()
             |> post(c.base, Map.put(body, "expected_grant_version", 4))
             |> json_response(409)

    for {field, value} <- [
          {"display_name", " "},
          {"policy_mode", "whenever"},
          {"permitted_resource_refs", ["station-gamma"]}
        ] do
      assert %{"error" => %{"details" => %{^field => _}}} =
               c |> admin() |> post(c.base, Map.put(body, field, value)) |> json_response(422)
    end

    {:ok, _revoked} =
      ControlProviders.revoke_account_grant(c.scope, c.grant.provider_account_grant_id, "Ended")

    assert %{"error" => %{"code" => "grant_revoked"}} =
             c |> admin() |> post(c.base, body) |> json_response(409)
  end

  test "validate and sync are results: ok, refused, and past the deadline", c do
    path = c.base <> "/" <> create!(c)["id"]

    assert %{"result" => %{"ok" => true, "message" => nil}, "provider" => %{"health" => health}} =
             c |> admin() |> post(path <> "/validate") |> json_response(200) |> Map.fetch!("data")

    assert health["validate"]["status"] == "healthy"

    assert %{"result" => %{"ok" => true, "stations" => 0}} =
             c |> admin() |> post(path <> "/sync") |> json_response(200) |> Map.fetch!("data")

    set_call_opts(validate_response: {:error, ProviderError.unavailable(:econnrefused)})

    assert %{
             "result" => %{"ok" => false, "message" => "The provider couldn't be reached."},
             "provider" => %{"health" => %{"validate" => %{"status" => "failed"}}}
           } =
             c |> admin() |> post(path <> "/validate") |> json_response(200) |> Map.fetch!("data")

    set_call_opts(
      deadline_ms: 50,
      validate_response: fn ->
        Process.sleep(1_000)
        {:ok, %{}}
      end
    )

    assert %{
             "result" => %{"ok" => false, "message" => "The provider didn't answer in time."},
             "provider" => %{"health" => %{"validate" => %{"status" => "failed"}}}
           } =
             c |> admin() |> post(path <> "/validate") |> json_response(200) |> Map.fetch!("data")

    assert c.member |> TestFixtures.member_conn() |> post(path <> "/sync") |> json_response(403)
  end

  test "archive needs a reason, works after the grant is revoked, then the provider is gone", c do
    path = c.base <> "/" <> create!(c)["id"]

    assert %{"error" => %{"details" => %{"reason" => "Say why."}}} =
             c |> admin() |> post(path <> "/archive", %{}) |> json_response(422)

    {:ok, _revoked} =
      ControlProviders.revoke_account_grant(c.scope, c.grant.provider_account_grant_id, "Ended")

    assert %{"provider" => %{"status" => %{"lifecycle_state" => "archived"}}} =
             c
             |> admin()
             |> post(path <> "/archive", %{"reason" => "Contract ended"})
             |> json_response(200)
             |> Map.fetch!("data")

    assert %{"error" => %{"code" => "provider_not_found"}} =
             c |> admin() |> post(path <> "/validate") |> json_response(404)

    assert %{"providers" => []} =
             c |> admin() |> get(c.base) |> json_response(200) |> Map.fetch!("data")
  end

  test "archive gives the in-use details and requires an explicit override with a reason", c do
    provider = ready_binding_provider!(c)
    transport_id = ready_binding!(c, provider)
    path = c.base <> "/" <> provider.provider_id <> "/archive"
    reservation = pending_reservation!(c, provider, transport_id)

    assert %{
             "error" => %{
               "code" => "provider_has_live_reservations",
               "details" => %{
                 "entity" => %{"id" => provider_id, "kind" => "provider"},
                 "uses" => %{
                   "booked_passes" => %{
                     "count" => 1,
                     "items" => [%{"id" => id, "state" => "pending", "spacecraft" => craft}]
                   }
                 }
               }
             }
           } = c |> admin() |> post(path, %{"reason" => "End service"}) |> json_response(409)

    assert provider_id == provider.provider_id
    assert id == reservation.provider_reservation_id
    assert craft == %{"id" => reservation.spacecraft_id, "name" => nil, "scid" => nil}

    assert %{"error" => %{"details" => %{"reason" => "Say why."}}} =
             c
             |> admin()
             |> post(path, %{"leave_live_reservations" => true})
             |> json_response(422)

    assert %{"error" => %{"details" => %{"leave_live_reservations" => "Use true or false."}}} =
             c
             |> admin()
             |> post(path, %{"reason" => "End service", "leave_live_reservations" => "true"})
             |> json_response(422)

    params = %{"reason" => "End service", "leave_live_reservations" => true}
    c.member |> TestFixtures.member_conn() |> post(path, params) |> json_response(403)

    assert %{"data" => %{"provider" => %{"status" => %{"lifecycle_state" => "archived"}}}} =
             c |> admin() |> post(path, params) |> json_response(200)

    release = "/api/v1/missions/#{c.mission_id}/passes/#{id}/release"

    assert %{"error" => %{"code" => "mission_provider_archived"}} =
             c
             |> admin()
             |> post(release, %{"expected_provider_revision" => reservation.provider_revision})
             |> json_response(409)
  end

  defp pending_reservation!(c, provider, transport_id) do
    org = c.scope.organization_id
    mission = c.mission_id
    {:ok, transport} = TransportStore.fetch_transport(org, mission, transport_id)

    {:ok, profile} =
      LinkProfiles.fetch_provider_profile(
        org,
        mission,
        transport.materialized_provider_profile_id
      )

    starts = DateTime.add(DateTime.utc_now(), 600)

    {:ok, reservation} =
      ProviderReservations.create_attempt(org, %{
        mission_id: mission,
        provider_id: provider.provider_id,
        provider_version: provider.version,
        transport_id: transport_id,
        transport_version: transport.version,
        service_profile_ref: transport.service_profile_ref,
        delivery_profile_ref: transport.delivery_profile_ref,
        provider_profile_id: profile.provider_profile_id,
        provider_profile_version: profile.version,
        scheduled_contact_id: "scheduled-archive-fixture",
        provider_opportunity_ref: "opportunity-archive-fixture",
        idempotency_key: "booking-archive-fixture",
        spacecraft_id: "spacecraft-archive-fixture",
        provider_spacecraft_ref: "SC-ARCHIVE",
        starts_at: starts,
        ends_at: DateTime.add(starts, 600),
        lifecycle_state: :pending
      })

    reservation
  end

  test "create, validate, sync and archive publish providers; archive publishes attention", c do
    ScopedReadUpdates.subscribe(:providers_changed, c.scope.organization_id, c.mission_id)
    path = c.base <> "/" <> create!(c)["id"]
    assert_receive {:providers_changed, _org, _mission}

    for action <- ["/validate", "/sync"] do
      c |> admin() |> post(path <> action) |> json_response(200)
      assert_receive {:providers_changed, _org, _mission}
    end

    set_call_opts(validate_response: {:error, ProviderError.unavailable(:econnrefused)})
    c |> admin() |> post(path <> "/validate") |> json_response(200)
    assert_receive {:providers_changed, _org, _mission}

    ScopedReadUpdates.subscribe(:attention_changed, c.scope.organization_id, c.mission_id)
    c |> admin() |> post(path <> "/archive", %{"reason" => "Done"}) |> json_response(200)
    assert_receive {:providers_changed, _org, _mission}
    # The archived provider leaves the provider_ephemeris findings too.
    assert_receive {:attention_changed, _org, _mission}

    c |> admin() |> post(path <> "/archive", %{}) |> json_response(422)
    refute_receive {:providers_changed, _org, _mission}, 50
  end
end
