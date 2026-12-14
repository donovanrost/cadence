defmodule Cadence.Platform.OrganizationPeople do
  @moduledoc """
  An organization administrator's People page: the members, invitations and permissions of an
  organization, and its service identities.

  Every function checks the acting scope itself; the console only hides what a scope may not do.
  The modules under this feature are its internals.
  """

  alias Cadence.Platform.OrganizationPeople.{Directory, ServiceIdentityAdministration}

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
end
