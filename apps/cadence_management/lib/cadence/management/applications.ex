defmodule Cadence.Management.Applications do
  @moduledoc """
  The managed applications a mission can install: the shipped application definitions, a mission's
  or spacecraft's installations of them, and the telemetry decommutation application's own
  configuration status.

  This is the feature's surface (ADR-025 section 4); its value types are under
  `Cadence.Management.Applications.Contracts`. Every function here forwards to the module that owns
  the rows or the rules.
  """

  alias Cadence.Management.Applications.ApplicationInstallations
  alias Cadence.Management.Applications.Registry
  alias Cadence.Management.Applications.TelemetryDecom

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

  @doc "The available application definitions that apply at a scope."
  def available_for_scope(scope), do: Registry.available_for_scope(scope)

  @doc "An available application definition by key and version."
  def fetch_available(application_key, version \\ :latest),
    do: Registry.fetch_available(application_key, version)

  # Telemetry decommutation

  @doc "The key the telemetry decommutation application installs under."
  def decom_application_key, do: TelemetryDecom.application_key()

  @doc "The id of the binding set a mission's decommutation applies as."
  def decom_binding_set_id(mission_id), do: TelemetryDecom.binding_set_id(mission_id)

  @doc "Whether a configured decommutation is applied, in the running binding set or not."
  def decom_status(config, active_binding_set_id),
    do: TelemetryDecom.status(config, active_binding_set_id)

  @doc "Records that an activation applied (or skipped) the mission's decommutation binding set."
  def decom_activation_applied(binding_set, metadata, fetch_active),
    do: TelemetryDecom.activation_applied(binding_set, metadata, fetch_active)

  @doc "Compiles the mission's binding contribution from its configured spacecraft decommutations."
  def compile_decom_contribution(organization_id, mission_id, configs, opts \\ []),
    do: TelemetryDecom.compile_mission_contribution(organization_id, mission_id, configs, opts)

  @doc "The packet rows a catalog revision offers for APID selection."
  def list_revision_apid_rows(organization_id, mission_id, catalog_revision_id),
    do: TelemetryDecom.list_revision_apid_rows(organization_id, mission_id, catalog_revision_id)
end
