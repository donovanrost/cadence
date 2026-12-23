defmodule Cadence.Platform.PlatformAdmins.ConsoleAdmin do
  @moduledoc """
  Platform administrators' writes for the console admin area (L7), each recorded in the platform
  audit (`PlatformAudit`) in the same transaction as the write: when the entry can't be written,
  the write is rolled back and the answer is `{:error, :audit_unavailable}` (#1297). Every call first checks `Access.authorize/1` (admin mode, an active
  platform admin), then reuses the organization-scoped function the People page uses, which a
  platform admin passes for any organization.
  """

  alias Cadence.Platform.OrganizationPeople
  alias Cadence.Platform.PlatformAdmins.{Access, OrganizationCreation, OrganizationInvitations}
  alias Cadence.Platform.PlatformAudit

  alias Cadence.Platform.Auth
  alias Cadence.Platform.Organizations

  @doc """
  Creates an organization and invites its first administrator. When the organization is created
  but the invitation fails, the result says both (`invitation: nil`, `invitation_error`).
  """
  def create_organization(scope, %{"name" => name, "slug" => slug, "first_admin_email" => email})
      when is_binary(name) and is_binary(slug) and is_binary(email) do
    with {:ok, admin} <- Access.authorize(scope),
         :ok <- email(email),
         {:ok, org} <- create(scope, admin, name, slug) do
      {invitation, error} =
        case invite(scope, admin, org["id"], email, "organization_admin") do
          {:ok, invitation} ->
            {%{email: invitation["email"], delivery: invitation["delivery"]}, nil}

          {:invalid, errors} ->
            {nil, errors |> Map.values() |> Enum.join(" ")}

          {:error, _reason} ->
            {nil, "The invitation couldn't be sent."}
        end

      {:ok,
       %{
         organization: %{id: org["id"], name: org["name"], slug: org["slug"]},
         invitation: invitation,
         invitation_error: error
       }}
    end
  end

  def create_organization(_scope, _params),
    do: {:invalid, %{"form" => "Enter a name, a slug and the first admin's email."}}

  @doc "Invites someone into any organization (`role`: member | organization_admin)."
  def invite_member(scope, organization_id, %{"email" => email, "role" => role})
      when is_binary(email) and is_binary(role) do
    with {:ok, admin} <- Access.authorize(scope),
         {:ok, _org} <- Organizations.fetch_organization(organization_id) do
      invite(scope, admin, organization_id, email, role)
    end
  end

  def invite_member(_scope, _organization_id, _params),
    do: {:invalid, %{"form" => "Enter an email and a role."}}

  def withdraw_invitation(scope, organization_id, invitation_id) do
    with {:ok, admin} <- Access.authorize(scope),
         :ok <-
           audited(
             admin,
             "invitation_withdrawn",
             fn ->
               OrganizationPeople.revoke_invitation(scope, organization_id, invitation_id)
             end,
             fn :ok -> {organization_id, {"invitation", invitation_id, nil}} end
           ) do
      {:ok, %{id: invitation_id, state: "withdrawn"}}
    end
  end

  def issue_service_identity(scope, %{"organization_id" => organization_id} = params) do
    input = Map.take(params, ~w(name capability mission_id))

    with {:ok, admin} <- Access.authorize(scope) do
      audited(
        admin,
        "service_identity_issued",
        fn ->
          OrganizationPeople.create_service_identity(scope, organization_id, people_params(input))
        end,
        fn %{service_identity: identity} ->
          {organization_id, {"service_identity", identity.id, identity.name}}
        end
      )
    end
  end

  def issue_service_identity(_scope, _params),
    do: {:invalid, %{"organization_id" => "is required"}}

  def rotate_service_identity(scope, organization_id, id) do
    with {:ok, admin} <- Access.authorize(scope) do
      audited(
        admin,
        "service_identity_rotated",
        fn -> OrganizationPeople.rotate_service_identity(scope, organization_id, id) end,
        fn issued -> {organization_id, {"service_identity", id, issued.service_identity.name}} end
      )
    end
  end

  def revoke_service_identity(scope, organization_id, id) do
    with {:ok, admin} <- Access.authorize(scope),
         # The name is read before the revoke: a revoked identity is no longer listed.
         names = Auth.service_identity_names(organization_id, [id]),
         :ok <-
           audited(
             admin,
             "service_identity_revoked",
             fn -> OrganizationPeople.revoke_service_identity(scope, organization_id, id) end,
             fn :ok -> {organization_id, {"service_identity", id, names[id]}} end
           ) do
      {:ok, %{id: id, state: "revoked"}}
    end
  end

  @doc """
  Admin mode entered or left (the session's own action; the actor is the signed-in user).
  `{:error, :audit_unavailable}` when the entry can't be written: entering is then refused.
  """
  def record_admin_mode(user_id, :entered, expires_at),
    do:
      PlatformAudit.record_event(user_id, "admin_mode_entered", %{
        details: %{"expires_at" => expires_at}
      })

  def record_admin_mode(user_id, :left, _expires_at),
    do: PlatformAudit.record_event(user_id, "admin_mode_left", %{})

  # The suggestion is read after the transaction: a taken slug fails the insert, which ends it.
  defp create(scope, admin, name, slug) do
    admin
    |> audited(
      "organization_created",
      fn -> OrganizationCreation.create(scope, %{"display_name" => name, "slug" => slug}) end,
      fn org -> {org["id"], {"organization", org["id"], org["name"]}} end
    )
    |> case do
      {:invalid, %{"slug" => message}} ->
        {:invalid,
         %{"slug" => message, "suggestion" => OrganizationCreation.suggestion(String.trim(slug))}}

      other ->
        other
    end
  end

  defp invite(scope, admin, organization_id, email, role) do
    input = %{
      "email" => email,
      "display_name" => "",
      "membership_role" => role,
      "grant_platform_admin" => false
    }

    audited(
      admin,
      "invitation_created",
      fn -> OrganizationInvitations.create(scope, organization_id, input) end,
      fn invitation ->
        {organization_id, {"invitation", invitation["id"], invitation["email"]}}
      end
    )
  end

  # The People page's create params (O6): name, capability, mission_id.
  defp people_params(input),
    do: %{
      "name" => input["name"],
      "capabilities" => List.wrap(input["capability"]),
      "mission_id" => input["mission_id"]
    }

  defp email(email) do
    email = String.trim(email)

    if byte_size(email) in 3..254 and String.match?(email, ~r/^[^\s@]+@[^\s@]+$/u),
      do: :ok,
      else: {:invalid, %{"first_admin_email" => "Enter a valid email address."}}
  end

  # The write and its platform audit entry in one transaction; `entry` gives the entry's
  # organization and target from the write's result.
  defp audited(admin, action, effect, entry),
    do:
      PlatformAudit.audited(admin.user_id, action, effect, fn result ->
        {organization_id, target} = entry.(result)
        %{organization_id: organization_id, target: target}
      end)
end
