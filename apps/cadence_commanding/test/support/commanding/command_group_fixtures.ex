defmodule Cadence.CommandGroupFixtures do
  @moduledoc false

  alias Cadence.Catalog.MissionModel.Layer
  alias Cadence.CommandAuthoringFixtures
  alias Cadence.Commanding.CommandGroups.Validation
  alias Cadence.CommandReviewFixtures
  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.ExactCommandAuthoringFixtures
  alias Cadence.Fleet.ActivationGenerations.ActiveBindingSetRow
  alias Cadence.Fleet.ChangeSets.{ChangeSetStore, Ledger}
  alias Cadence.Fleet.Configuration.AuthoredVersions
  alias Cadence.Fleet.ModelPromotion.Withdrawal
  alias Cadence.Fleet.Snapshot
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.LinkProfiles
  alias Cadence.MissionModelApproval
  alias Cadence.Models.MissionModels
  alias Cadence.Models.MissionModels.Compositions

  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Accounts.{OrganizationMembershipRow, UserRow}

  alias Cadence.Boundary.Ids
  alias Cadence.Commanding.CommandPreflight
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  @doc """
  A mission with the exact-authoring catalog active and `count` commandable spacecraft (ids
  `"<prefix>-1"…`; give a second mission its own prefix, spacecraft ids being global).
  """
  def setup!(count \\ 2, prefix \\ "sc") do
    c = CommandReviewFixtures.scope!()
    model = ExactCommandAuthoringFixtures.activate!(c.org, c.mission)

    spacecraft =
      for i <- 1..count do
        id = "#{prefix}-#{i}"

        {:ok, _} =
          SpacecraftStore.persist_spacecraft(
            c.org,
            Spacecraft.new(%{
              spacecraft_id: id,
              organization_id: c.org,
              mission_id: c.mission,
              display_name: "SC-#{i}"
            })
          )

        CommandAuthoringFixtures.target!(c.org, c.mission, %{
          source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(id),
          spacecraft_id: id,
          display_name: "SC-#{i}"
        })

        id
      end

    Map.merge(c, %{
      ids: model.commands_by_name,
      revision_id: model.revision_id,
      spacecraft: spacecraft
    })
  end

  @doc """
  Every craft of `c` runs the revision the mission's active generation was imported with: a fleet
  snapshot on the active generation (what `Fleet.ModelPromotion.WithdrawnPins` reads). `manifests` is `%{
  spacecraft_id => model manifest}` for the craft that run another revision (`head_manifest!/1`).
  """
  def pin_fleet!(c, manifests \\ %{}) do
    row = Repo.get!(ActiveBindingSetRow, c.mission)
    metadata = JsonDocument.unwrap_value(row.metadata)

    entries =
      Map.new(c.spacecraft, fn id ->
        {id,
         %{
           "configuration_revision_id" => "rev-#{id}",
           "configuration_version" => 1,
           "catalog_revision_id" => "cat-1",
           "commanding_enabled" => true,
           "document" =>
             Map.merge(ConfigurationInput.empty(), %{
               "catalog_revision_id" => "cat-1",
               "commanding_enabled" => true
             }),
           "mission_model" => Map.get(manifests, id, metadata["mission_model"]),
           "source_endpoint_ids" => [SourceEndpoints.managed_source_endpoint_id(id)],
           "telemetry_capability_ids" => []
         }}
      end)

    {:ok, fleet} = Snapshot.store(c.mission, entries)

    Repo.update!(
      Ecto.Changeset.change(row,
        metadata: JsonDocument.wrap_value(Map.merge(metadata, Snapshot.metadata(fleet, nil)))
      )
    )

    :ok
  end

  @doc """
  The acknowledgement a person gives the `model_approval_withdrawn` HOLD of `draft`'s preflight
  (what submit and GO need once the approval is withdrawn), as `GroupSubmission` takes it.
  """
  def withdrawal_ack(c, draft) do
    {:ok, preflight} = CommandPreflight.run(c.org, c.mission, actor(c), draft)
    check = Enum.find(preflight.checks, &(&1.key == :model_approval_withdrawn))

    [
      %{
        key: "model_approval_withdrawn",
        hold_basis: check.hold_basis,
        note: "Seen.",
        preflight_digest: preflight.digest
      }
    ]
  end

  @doc """
  The model manifests of `c`'s model composed (`:base`, approved) and compiled at an authored head
  (`:head`, ADR-020 P3): the mission's authored layer is recorded as a version by an applied
  monitoring change set, and the composition is compiled at it. The head revision's approval is
  its base's. Both run the same commands as `c`'s model.
  """
  def head_manifests!(c) do
    # The exact-authoring model is imported as one layer; compose it, and link its base.
    {:ok, imported} = MissionModels.fetch_revision(c.org, c.mission, c.revision_id)

    {:ok, composition} =
      Compositions.insert_or_get(
        c.org,
        c.mission,
        Enum.map(imported.layer_ids, &{&1, "/"}),
        %{"actor_kind" => "system", "system_id" => "fixture"}
      )

    {:ok, base_id} =
      Compositions.effective_revision(
        c.org,
        c.mission,
        composition.composition_id,
        nil
      )

    MissionModelApproval.approve!(c.org, c.mission, base_id)

    suffix = Integer.to_string(System.unique_integer([:positive]))

    {:ok, layer} =
      MissionModels.persist_layer(
        Layer.new(%{
          organization_id: c.org,
          mission_id: c.mission,
          layer_kind: :authored,
          name: "mission monitoring",
          declarations: [%{kind: :parameter, qualified_name: "/authored/" <> suffix}]
        })
      )

    # A monitoring change set applied directly approved the layer: recorded during its apply, as
    # the revision the apply writes, and held to the applied set at commit (#451 M2; the
    # sandbox never commits, so SET CONSTRAINTS ALL IMMEDIATE stands in).
    Ledger.ensure_head(c.org, c.mission)

    {:ok, set} =
      Repo.transaction(fn ->
        ChangeSetStore.lock_or_open(
          c.org,
          c.mission,
          1,
          %{"kind" => "user", "id" => "u"},
          "monitoring"
        )
      end)

    set =
      set
      |> Ecto.Changeset.change(policy_document: %{"approval_required" => false})
      |> Repo.update!()

    {:ok, {:ok, _version}} =
      Repo.transaction(fn ->
        head = Ledger.lock_head(c.org, c.mission)
        number = head.revision_number + 1
        result = AuthoredVersions.record(c.org, c.mission, layer.layer_id, set, number)

        {:ok, revision} =
          Ledger.record(
            head,
            %{
              kind: "change_set",
              change_set_id: set.change_set_id,
              applied_by: %{"kind" => "user", "id" => "u"},
              submitted_by: %{"kind" => "user", "id" => "u"},
              applied_at: DateTime.utc_now(),
              reason: "monitoring",
              summary: "monitoring"
            },
            []
          )

        set
        |> Ecto.Changeset.change(
          state: "applied",
          applied_revision_number: revision.revision_number
        )
        |> Repo.update!()

        Repo.query!("SET CONSTRAINTS ALL IMMEDIATE")
        Repo.query!("SET CONSTRAINTS ALL DEFERRED")
        result
      end)

    {:ok, head_revision} =
      Compositions.effective_revision(
        c.org,
        c.mission,
        composition.composition_id,
        layer.layer_id
      )

    %{base: manifest!(c, base_id), head: manifest!(c, head_revision)}
  end

  defp manifest!(c, revision_id) do
    {:ok, revision} = MissionModels.fetch_revision(c.org, c.mission, revision_id)
    {:ok, plans} = MissionModels.fetch_runtime_plans(c.org, c.mission, revision_id)
    MissionModels.manifest(revision, plans)
  end

  @doc "Withdraws the approval of the revision `pin_fleet!/1`'s craft run, through the real path."
  def withdraw_approval!(c, revision_id \\ nil) do
    {:ok, _revision} =
      Withdrawal.withdraw(
        c.scope,
        c.mission,
        revision_id || c.revision_id,
        "Limits were wrong"
      )

    :ok
  end

  def command(c, name, args), do: %{command_id: c.ids[name], argument_values: args}

  @doc """
  A confirmed booking for `spacecraft_id` whose uplink leg the provider confirmed (it carries the
  command window), so preflight's `contact` check is GO (DECISIONS #60). `org`/`mission` are ids.
  """
  def commandable_pass!(org, mission, spacecraft_id, starts_at \\ nil, opts \\ []) do
    starts_at = starts_at || DateTime.add(DateTime.utc_now(), 1_800)
    suffix = System.unique_integer([:positive])
    insert_pass!(pass_context!(org, mission, suffix), suffix, spacecraft_id, starts_at, opts)
  end

  @doc """
  Many confirmed, uplink-confirmed bookings on one provider and transport (`commandable_pass!/5`
  makes a provider and a transport each): `specs` is `[{spacecraft_id, starts_at}]`. `uplink_status:`
  (default `"included"`) is what the provider confirmed of the uplink leg.
  """
  def commandable_passes!(org, mission, specs, opts \\ []) do
    context = pass_context!(org, mission, System.unique_integer([:positive]))

    for {spacecraft_id, starts_at} <- specs do
      insert_pass!(context, System.unique_integer([:positive]), spacecraft_id, starts_at, opts)
    end
  end

  defp pass_context!(org, mission, suffix) do
    provider = ProviderChangeFixtures.persist_provider!(org, mission, suffix, %{})

    {:ok, transport} =
      Transports.persist_transport(
        org,
        Transport.new(%{
          transport_id: "transport-pass-#{suffix}",
          mission_id: mission,
          display_name: "Provider uplink",
          origin: :provider_managed,
          mission_provider_id: provider.provider_id,
          mission_provider_version: provider.version,
          service_profile_ref: %{"id" => "service-downlink", "version" => 3},
          delivery_profile_ref: %{"id" => "delivery-cadence", "version" => 7}
        })
      )

    {:ok, profile} =
      LinkProfiles.fetch_provider_profile(
        org,
        mission,
        transport.materialized_provider_profile_id
      )

    %{org: org, mission: mission, provider: provider, transport: transport, profile: profile}
  end

  defp insert_pass!(context, suffix, spacecraft_id, starts_at, opts) do
    %{org: org, mission: mission, provider: provider, transport: transport, profile: profile} =
      context

    id = "provider-reservation-pass-#{suffix}"

    %ProviderReservation{
      provider_reservation_id: id,
      organization_id: org,
      mission_id: mission,
      provider_id: provider.provider_id,
      provider_version: provider.version,
      provider_revision: 1,
      transport_id: transport.transport_id,
      transport_version: transport.version,
      service_profile_ref: transport.service_profile_ref,
      delivery_profile_ref: transport.delivery_profile_ref,
      provider_profile_id: profile.provider_profile_id,
      provider_profile_version: profile.version,
      scheduled_contact_id: "contact-" <> id,
      provider_contact_ref: "provider-contact-" <> id,
      provider_opportunity_ref: "opportunity-" <> id,
      idempotency_key: "key-" <> id,
      lifecycle_state: :confirmed,
      pass_phase: :scheduled,
      delivery_state: :pending,
      spacecraft_id: spacecraft_id,
      provider_spacecraft_ref: spacecraft_id,
      starts_at: starts_at,
      ends_at: DateTime.add(starts_at, 600),
      request_document: %{"uplink" => %{"routing_rule_id" => "routing-rule-test"}},
      provider_confirmed_snapshot_document: %{
        "uplink" => %{"status" => Keyword.get(opts, :uplink_status, "included")},
        "ground_station_ref" => Keyword.get(opts, :station_ref)
      }
    }
    |> ProviderReservationRow.changeset()
    |> Repo.insert!()
  end

  def draft(spacecraft_ids, commands, extra \\ %{}) do
    Map.merge(
      %{
        title: "Load shed",
        # The operator's explicit endpoint (an audited override); route-based resolution is
        # covered by Cadence.GroundNetwork.Comms.UplinkResolutionTest.
        targets:
          Enum.map(
            spacecraft_ids,
            &%{
              spacecraft_id: &1,
              source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(&1)
            }
          ),
        commands: commands,
        priority: 3
      },
      extra
    )
  end

  def actor(c), do: %{"actor_kind" => "user", "user_id" => c.scope.user.user_id}

  @doc "The digest a preflight would have shown for `draft`."
  def digest(c, draft) do
    {:ok, validated} = Validation.validate(c.org, c.mission, actor(c), draft)
    validated.digest
  end

  @doc "Another operator (a member of the same organization) with their own scope."
  def operator!(c, name \\ "Second Operator", role \\ :organization_admin) do
    id = Ids.new("operator")
    user = User.new(%{user_id: id, email: "#{id}@example.test", display_name: name})
    Repo.insert!(UserRow.changeset(user))

    member =
      OrganizationMembership.new(%{
        user_id: id,
        organization_id: c.org,
        role: role
      })

    Repo.insert!(OrganizationMembershipRow.changeset(member))
    {:ok, org} = Organizations.fetch_organization(c.org)

    Scope.new(%{
      user: user,
      organization_id: c.org,
      organization: org,
      organization_membership: member
    })
  end
end
