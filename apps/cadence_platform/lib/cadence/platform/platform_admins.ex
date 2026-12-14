defmodule Cadence.Platform.PlatformAdmins do
  @moduledoc """
  What a platform administrator does in admin mode: organizations, invitations and service
  identities across organizations, each recorded in the platform audit (`Cadence.Platform.PlatformAudit`).

  Every function checks the acting scope itself; the console only hides what a scope may not do.
  The modules under this feature are its internals.
  """

  alias Cadence.Platform.PlatformAdmins.{Access, ConsoleAdmin, OrganizationCreation}

  @doc "Admits a scope that is a fresh, active platform administrator in admin mode."
  def authorize(scope), do: Access.authorize(scope)

  @doc "Creates an organization and invites its first administrator (admin mode)."
  def create_organization(scope, params), do: ConsoleAdmin.create_organization(scope, params)

  @doc "Invites someone into any organization (admin mode)."
  def invite_member(scope, organization_id, params),
    do: ConsoleAdmin.invite_member(scope, organization_id, params)

  @doc "Withdraws a pending invitation of any organization (admin mode)."
  def withdraw_invitation(scope, organization_id, invitation_id),
    do: ConsoleAdmin.withdraw_invitation(scope, organization_id, invitation_id)

  @doc "Issues a service identity in any organization (admin mode)."
  def issue_service_identity(scope, params),
    do: ConsoleAdmin.issue_service_identity(scope, params)

  @doc "Rotates a service identity's key in any organization (admin mode)."
  def rotate_service_identity(scope, organization_id, id),
    do: ConsoleAdmin.rotate_service_identity(scope, organization_id, id)

  @doc "Revokes a service identity of any organization (admin mode)."
  def revoke_service_identity(scope, organization_id, id),
    do: ConsoleAdmin.revoke_service_identity(scope, organization_id, id)

  @doc "Records that admin mode was entered or left (the session's own action)."
  def record_admin_mode(user_id, mode, expires_at),
    do: ConsoleAdmin.record_admin_mode(user_id, mode, expires_at)

  @doc "A free variant of `slug` to suggest when it is taken, or nil."
  @spec organization_slug_suggestion(binary()) :: binary() | nil
  def organization_slug_suggestion(slug), do: OrganizationCreation.suggestion(slug)
end
