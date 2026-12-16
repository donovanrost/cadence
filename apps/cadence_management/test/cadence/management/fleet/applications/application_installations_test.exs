# planes:home management
# The application definitions and change-set kinds this test reads are registered in Management's config.
defmodule Cadence.Fleet.Applications.ApplicationInstallationsTest do
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Applications.ApplicationInstallations
  alias Cadence.Fleet.Applications.Contracts.ConsoleContext
  alias Cadence.Fleet.Spacecraft.SpacecraftStore

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Platform.Auth.Contracts.Scope

  @organization_id "org-application-installations"
  @mission_id "mission-application-installations"
  @spacecraft_id "spacecraft-application-installations"

  setup do
    persist_mission_scope(@organization_id, @mission_id)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: @spacecraft_id,
        organization_id: @organization_id,
        mission_id: @mission_id,
        display_name: "Installation Test Spacecraft"
      })

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft)

    scope = %Scope{
      actor_kind: :user,
      organization_id: @organization_id,
      user: %{user_id: "installation-operator"},
      organization_membership: %{lifecycle_state: :active}
    }

    console_context = ConsoleContext.spacecraft(@mission_id, @spacecraft_id)

    %{scope: scope, console_context: console_context}
  end

  test "installs once per application and scope and records an idempotent lifecycle", context do
    assert {:ok, installed} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert installed.application_key == "telemetry_decom"
    assert installed.application_version == 1
    assert installed.scope_kind == :spacecraft
    assert installed.scope_id == @spacecraft_id
    assert installed.lifecycle_state == :installed

    assert {:ok, same_installation} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert same_installation.application_installation_id ==
             installed.application_installation_id

    assert {:ok, [listed]} =
             ApplicationInstallations.list(context.scope, context.console_context)

    assert listed.application_installation_id == installed.application_installation_id

    assert {:ok, [event]} =
             ApplicationInstallations.list_events(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert event.event_type == :installed
    assert event.actor_id == "installation-operator"
  end

  test "fails closed when a caller requests an installation page above the hard cap", context do
    assert {:error, :application_installation_bounds_exceeded} =
             ApplicationInstallations.list_page(
               context.scope,
               context.console_context,
               max_total: 101
             )
  end

  test "keeps one installation across disable, uninstall, and reinstall transitions", context do
    assert {:ok, installed} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:ok, disabled} =
             ApplicationInstallations.disable(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert disabled.lifecycle_state == :disabled

    assert {:error, :application_installation_disabled} =
             ApplicationInstallations.fetch_installed(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:ok, enabled} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert enabled.application_installation_id == installed.application_installation_id
    assert enabled.lifecycle_state == :installed

    assert {:ok, uninstalled} =
             ApplicationInstallations.uninstall(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert uninstalled.application_installation_id == installed.application_installation_id
    assert uninstalled.lifecycle_state == :uninstalled

    assert {:error, :application_installation_uninstalled} =
             ApplicationInstallations.fetch_installed(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:ok, same_uninstalled} =
             ApplicationInstallations.uninstall(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert same_uninstalled == uninstalled

    assert {:ok, reinstalled} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert reinstalled.application_installation_id == installed.application_installation_id
    assert reinstalled.lifecycle_state == :installed

    assert {:ok, events} =
             ApplicationInstallations.list_events(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert Enum.map(events, & &1.event_type) == [
             :installed,
             :disabled,
             :enabled,
             :uninstalled,
             :reinstalled
           ]
  end

  test "keeps spacecraft installations off the mission host", context do
    assert {:ok, spacecraft_installation} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert spacecraft_installation.scope_kind == :spacecraft
    assert spacecraft_installation.scope_id == @spacecraft_id

    assert {:ok, []} =
             ApplicationInstallations.list(context.scope, ConsoleContext.mission(@mission_id))

    assert {:ok, [listed_spacecraft_installation]} =
             ApplicationInstallations.list(context.scope, context.console_context)

    assert listed_spacecraft_installation.application_installation_id ==
             spacecraft_installation.application_installation_id
  end

  test "requires mission authority for installation mutations", context do
    unauthorized_scope = %Scope{
      actor_kind: :user,
      organization_id: @organization_id,
      user: %{user_id: "unauthorized-operator"}
    }

    assert {:error, :forbidden} =
             ApplicationInstallations.install(
               unauthorized_scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:ok, _installation} =
             ApplicationInstallations.install(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:error, :forbidden} =
             ApplicationInstallations.disable(
               unauthorized_scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:error, :forbidden} =
             ApplicationInstallations.uninstall(
               unauthorized_scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:error, :forbidden} =
             ApplicationInstallations.fetch(
               unauthorized_scope,
               context.console_context,
               "telemetry_decom"
             )

    assert {:error, :forbidden} =
             ApplicationInstallations.list(unauthorized_scope, context.console_context)
  end

  test "rejects applications on unsupported hosts and requires an installed record", context do
    assert {:error, :unsupported_application_context} =
             ApplicationInstallations.install(
               context.scope,
               ConsoleContext.mission(@mission_id),
               "telemetry_decom"
             )

    assert {:error, :application_not_installed} =
             ApplicationInstallations.fetch_installed(
               context.scope,
               context.console_context,
               "telemetry_decom"
             )
  end
end
