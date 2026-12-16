defmodule Cadence.Fleet.Applications do
  @moduledoc """
  The managed applications a mission can install: the shipped application definitions, a mission's
  or spacecraft's installations of them. The decommutation application is Telemetry's (`Cadence.Management.TelemetryDecom`) and registers its definition through `:application_definitions`.

  This is the feature's surface (ADR-025 section 4); its value types are under
  `Cadence.Fleet.Applications.Contracts`. Every function here forwards to the module that owns
  the rows or the rules.
  """

  alias Cadence.Fleet.Applications.ApplicationInstallations
  alias Cadence.Fleet.Applications.MissionBindingComposer
  alias Cadence.Fleet.Applications.Registry

  # Installations

  @doc "Installs (or re-enables) an application at the console context's placement."
  def install(scope, console_context, application_key, opts \\ []),
    do: ApplicationInstallations.install(scope, console_context, application_key, opts)

  @doc "Disables an installed application."
  def disable(scope, console_context, application_key),
    do: ApplicationInstallations.disable(scope, console_context, application_key)

  @doc "Uninstalls an application."
  def uninstall(scope, console_context, application_key),
    do: ApplicationInstallations.uninstall(scope, console_context, application_key)

  @doc "The installed (not disabled or uninstalled) installation of an application."
  def fetch_installed(scope, console_context, application_key),
    do: ApplicationInstallations.fetch_installed(scope, console_context, application_key)

  @doc "The installations at a console context's placement."
  def list_installations(scope, console_context),
    do: ApplicationInstallations.list(scope, console_context)

  @doc "The installations with the given ids, by id."
  def installed_by_ids(organization_id, mission_id, ids),
    do: ApplicationInstallations.installed_by_ids(organization_id, mission_id, ids)

  @doc "Keys of the applications installed in a mission that contribute a settings section."
  def settings_application_keys(organization_id, mission_id),
    do: ApplicationInstallations.settings_application_keys(organization_id, mission_id)

  @doc "The installation rows of one application across the given spacecraft."
  def configuration_bases(organization_id, mission_id, spacecraft_ids, application_key),
    do:
      ApplicationInstallations.configuration_bases(
        organization_id,
        mission_id,
        spacecraft_ids,
        application_key
      )

  # Definitions

  @doc "Every shipped application definition."
  def all_applications, do: Registry.all()

  @doc "The available application definitions."
  def available, do: Registry.available()

  @doc "The available application definitions that apply at a scope."
  def available_for_scope(scope), do: Registry.available_for_scope(scope)

  @doc "An available application definition by key and version."
  def fetch_available(application_key, version \\ :latest),
    do: Registry.fetch_available(application_key, version)

  @doc "The one mission binding set every application's contribution applies to."
  def mission_binding_set_id(mission_id), do: MissionBindingComposer.binding_set_id(mission_id)
end
