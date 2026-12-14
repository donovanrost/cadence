defmodule Cadence.Platform.Administration do
  @moduledoc """
  Platform administration: what a platform administrator does in admin mode (organizations, invitations,
  service identities across organizations, the platform audit), and what an organization's own
  administrators do for their people (members, roles, invitations, service identities, missions).

  Every function checks the acting scope itself; the console only hides what a scope may not do.
  The modules under this feature are its internals.
  """

  alias Cadence.Platform.Administration.PlatformNames
  alias Cadence.Platform.Missions.ConsoleMissions
  alias Cadence.Platform.OrganizationPeople.{Directory, ServiceIdentityAdministration}
  alias Cadence.Platform.PlatformAdmins.{Access, ConsoleAdmin, OrganizationCreation}
  alias Cadence.Platform.PlatformAudit

  # --- Admin mode: platform administrators across organizations -------------------------------

  @doc "Admits a scope that is a fresh, active platform administrator in admin mode."
  def authorize_admin(scope), do: Access.authorize(scope)

  @doc "Creates an organization and invites its first administrator (admin mode)."
  def admin_create_organization(scope, params),
    do: ConsoleAdmin.create_organization(scope, params)

  @doc "Invites someone into any organization (admin mode)."
  def admin_invite_member(scope, organization_id, params),
    do: ConsoleAdmin.invite_member(scope, organization_id, params)

  @doc "Withdraws a pending invitation of any organization (admin mode)."
  def admin_withdraw_invitation(scope, organization_id, invitation_id),
    do: ConsoleAdmin.withdraw_invitation(scope, organization_id, invitation_id)

  @doc "Issues a service identity in any organization (admin mode)."
  def admin_issue_service_identity(scope, params),
    do: ConsoleAdmin.issue_service_identity(scope, params)

  @doc "Rotates a service identity's key in any organization (admin mode)."
  def admin_rotate_service_identity(scope, organization_id, id),
    do: ConsoleAdmin.rotate_service_identity(scope, organization_id, id)

  @doc "Revokes a service identity of any organization (admin mode)."
  def admin_revoke_service_identity(scope, organization_id, id),
    do: ConsoleAdmin.revoke_service_identity(scope, organization_id, id)

  @doc "Records that admin mode was entered or left (the session's own action)."
  def record_admin_mode(user_id, mode, expires_at),
    do: ConsoleAdmin.record_admin_mode(user_id, mode, expires_at)

  @doc "A free variant of `slug` to suggest when it is taken, or nil."
  @spec organization_slug_suggestion(binary()) :: binary() | nil
  def organization_slug_suggestion(slug), do: OrganizationCreation.suggestion(slug)

  @doc "People's display names across organizations, for a platform administrator in admin mode."
  @spec platform_display_names(term(), [binary()]) ::
          {:ok, %{binary() => binary() | nil}} | {:error, term()}
  def platform_display_names(scope, user_ids), do: PlatformNames.display_names(scope, user_ids)

  # --- The platform audit ---------------------------------------------------------------------

  @doc "Records one platform action; never raises (an audit write failure is logged)."
  @spec record_platform_event(binary(), binary(), map()) :: :ok
  def record_platform_event(actor_id, action, attrs \\ %{}),
    do: PlatformAudit.record(actor_id, action, attrs)

  @doc "Platform audit events, newest first; `after` is the last id of the previous page."
  def list_platform_events(opts \\ []), do: PlatformAudit.list(opts)

  @doc "Who created each of these organizations, when recorded: `%{organization_id => actor_id}`."
  @spec platform_event_creators([binary()]) :: %{binary() => binary()}
  def platform_event_creators(organization_ids), do: PlatformAudit.creators(organization_ids)

  # --- An organization's people ---------------------------------------------------------------

  @doc "The organization's people directory (members, invitations, roles)."
  def organization_people(scope, organization_id, opts \\ []),
    do: Directory.load(scope, organization_id, opts)

  @doc "Service identities for organization administrators."
  def organization_service_identities(scope, organization_id),
    do: Directory.service_identities(scope, organization_id)

  @doc "The organization capabilities `scope` holds in `organization_id`."
  @spec organization_permissions(term(), binary()) :: [binary()]
  def organization_permissions(scope, organization_id),
    do: Directory.permissions(scope, organization_id)

  @doc "Invites `email` with a role; returns the invitation and whether mail was submitted."
  def invite_person(scope, organization_id, params),
    do: Directory.invite(scope, organization_id, params)

  @doc "Changes a member's role; the last organization administrator can't be demoted."
  def change_member_role(scope, organization_id, user_id, params),
    do: Directory.change_role(scope, organization_id, user_id, params)

  @doc "Removes a member; the last organization administrator can't be removed."
  def remove_member(scope, organization_id, user_id),
    do: Directory.remove_member(scope, organization_id, user_id)

  @doc "Revokes a pending invitation; its link stops working."
  def revoke_invitation(scope, organization_id, invitation_id),
    do: Directory.revoke_invitation(scope, organization_id, invitation_id)

  @doc "Resends a pending invitation with a fresh link."
  def resend_invitation(scope, organization_id, invitation_id),
    do: Directory.resend_invitation(scope, organization_id, invitation_id)

  @doc "Creates a service identity; the API token is returned once."
  def create_service_identity(scope, organization_id, params),
    do: ServiceIdentityAdministration.create(scope, organization_id, params)

  @doc "Rotates a service identity's key; the new API token is returned once."
  def rotate_service_identity(scope, organization_id, service_identity_id),
    do: ServiceIdentityAdministration.rotate(scope, organization_id, service_identity_id)

  @doc "Revokes a service identity."
  def revoke_service_identity(scope, organization_id, service_identity_id),
    do: ServiceIdentityAdministration.revoke(scope, organization_id, service_identity_id)

  @doc "Records people as accountable for a service identity."
  def record_service_identity_accountable(scope, organization_id, service_identity_id, params),
    do:
      ServiceIdentityAdministration.record_accountable(
        scope,
        organization_id,
        service_identity_id,
        params
      )

  # --- Missions -------------------------------------------------------------------------------

  @doc "`{slug, available, suggestion | nil}` for a mission slug."
  def check_mission_slug(scope, organization_id, slug),
    do: ConsoleMissions.slug(scope, organization_id, slug)

  @doc "Creates a mission in the organization."
  def create_mission(scope, organization_id, params),
    do: ConsoleMissions.create(scope, organization_id, params)
end
