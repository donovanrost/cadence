defmodule CadenceWeb.Console.Platform.SessionController do
  @moduledoc """
  Console bootstrap (`GET /api/v1/session`), sign-out (`DELETE /api/v1/session`),
  default-organization selection (`PUT /api/v1/session/organization`) and admin mode (L6:
  `POST` / `DELETE /api/v1/session/admin-mode`). Contract: docs/apogee/api/session.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Notifications
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.PlatformAdmins
  alias Cadence.Platform.UserMemberships
  alias CadenceWeb.AdminMode
  alias CadenceWeb.Console.Access
  alias CadenceWeb.Console.Capabilities
  alias CadenceWeb.Console.Platform.SessionJSON
  alias CadenceWeb.Console.Problem
  alias CadenceWeb.ConsoleSocket
  alias CadenceWeb.Endpoint

  def show(conn, _params) do
    render_session(conn, conn.assigns.current_scope)
  end

  @doc """
  Signs this browser out (#664): revokes the session token, then disconnects that session's live
  sockets, then drops and renews the cookie session. Revoking first means a socket that reconnects
  straight away is refused. A person only: service identities aren't in `ServiceAccess`.
  """
  def delete(conn, _params) do
    session_token = conn.assigns.console_credentials.session_token
    :ok = Auth.revoke_user_session(session_token)
    Endpoint.broadcast(ConsoleSocket.id_for_session_token(session_token), "disconnect", %{})

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> send_resp(:no_content, "")
  end

  def update_organization(conn, %{"organization_id" => organization_id})
      when is_binary(organization_id) do
    scope = conn.assigns.current_scope

    with :ok <- authorize_selection(scope, organization_id),
         credentials = %{
           conn.assigns.console_credentials
           | current_organization_id: organization_id
         },
         {:ok, rescoped} <- Access.authenticate(credentials) do
      conn
      |> put_session(:current_organization_id, organization_id)
      |> render_session(rescoped)
    else
      {:error, reason} -> Problem.respond(conn, reason)
    end
  end

  # The shell resolves URL org slugs; a platform admin in admin mode can open
  # any organization this way (qa #15), others only their memberships.
  def update_organization(conn, %{"organization_slug" => slug}) when is_binary(slug) do
    case Organizations.fetch_organization_by_slug(slug) do
      {:ok, organization} ->
        update_organization(conn, %{"organization_id" => organization.organization_id})

      {:error, _not_found} ->
        Problem.respond(conn, :organization_not_found)
    end
  end

  def update_organization(conn, _params) do
    Problem.respond(conn, :invalid_params, %{
      organization_id: "is required (or organization_slug)"
    })
  end

  @doc """
  Enters admin mode for an eligible platform admin: the password is checked through the attempt
  limit like sign-in, and admin mode lasts `AdminMode.expires_at/0` (1 h). Entering while on
  starts a fresh hour. This is the only way into admin mode (no sign-in turns it on, #1290), and
  every entry writes `admin_mode_entered` with its `expires_at` to the platform audit before the
  session gets admin mode: when the entry can't be written, admin mode isn't granted (503
  `audit_unavailable`, #1297). The environment admin steps up here too, with its environment
  password.
  """
  def enter_admin_mode(conn, %{"password" => password}) when is_binary(password) do
    scope = conn.assigns.current_scope

    with true <- Scope.platform_admin_eligible?(scope),
         :ok <- Auth.verify_user_password(scope.user, password, ip: conn.remote_ip),
         expires_at = AdminMode.expires_at(),
         :ok <- PlatformAdmins.record_admin_mode(scope.user.user_id, :entered, iso(expires_at)) do
      conn
      |> put_session(:admin_mode_expires_at, expires_at)
      |> json(%{data: %{expires_at: iso(expires_at)}})
    else
      false ->
        Problem.respond(conn, :forbidden)

      {:error, :invalid_credentials} ->
        Problem.respond(conn, :password_incorrect)

      {:error, :audit_unavailable} ->
        Problem.respond(conn, :audit_unavailable)

      {:error, {:too_many_attempts, retry_after}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(retry_after))
        |> Problem.respond(:too_many_attempts, %{retry_after: retry_after})
    end
  end

  def enter_admin_mode(conn, _params),
    do: Problem.respond(conn, :invalid_params, %{password: "is required"})

  @doc """
  Leaves admin mode (idempotent). Leaving only removes authority, so it happens even when its
  `admin_mode_left` entry can't be written (the failure is logged).
  """
  def leave_admin_mode(conn, _params) do
    if is_integer(get_session(conn, :admin_mode_expires_at)),
      do:
        _ = PlatformAdmins.record_admin_mode(conn.assigns.current_scope.user.user_id, :left, nil)

    conn
    |> delete_session(:admin_mode_expires_at)
    |> send_resp(:no_content, "")
  end

  defp render_session(conn, %Scope{} = scope) do
    session =
      SessionJSON.session(%{
        scope: scope,
        organizations: organizations(scope),
        csrf_token: get_csrf_token(),
        admin_mode_expires_at: admin_mode_expires_at(conn)
      })

    # L21: the org switcher footer and /no-organization show it on every page. #709: the account
    # menu's unread notices, counted over the same rows GET /account/notices lists.
    json(conn, %{
      data:
        session
        |> Map.put(:pending_invitations_count, pending_invitations(scope))
        |> Map.put(
          :unread_notices_count,
          Notifications.listed_unread_count(scope.user.user_id)
        )
    })
  end

  defp pending_invitations(%Scope{user: user}),
    do: Accounts.count_pending_invitations_for_user(user.user_id)

  # Memberships, plus the current organization when a platform admin in admin
  # mode is viewing one they are not a member of. Capabilities are computed per
  # organization with the same Scope rules the server enforces there.
  defp organizations(%Scope{user: user} = scope) do
    memberships =
      Enum.map(UserMemberships.for_user(user.user_id), fn entry ->
        {entry.organization, entry.membership}
      end)

    entries =
      case scope.organization do
        nil ->
          memberships

        organization ->
          if Enum.any?(memberships, fn {org, _membership} ->
               org.organization_id == organization.organization_id
             end),
             do: memberships,
             else: memberships ++ [{organization, nil}]
      end

    Enum.map(entries, fn {organization, membership} ->
      org_scope =
        Scope.new(%{
          user: user,
          organization_id: organization.organization_id,
          organization: organization,
          organization_membership: membership,
          admin_mode?: scope.admin_mode?
        })

      %{
        organization: organization,
        role: membership && membership.role,
        capabilities: Capabilities.organization(org_scope),
        missions: Missions.list_missions(organization.organization_id)
      }
    end)
  end

  defp authorize_selection(%Scope{} = scope, organization_id) do
    result =
      if Scope.admin_mode?(scope) do
        Organizations.fetch_organization(organization_id)
      else
        Accounts.fetch_user_membership(scope.user.user_id, organization_id)
      end

    case result do
      {:ok, _found} -> :ok
      {:error, _reason} -> {:error, :organization_not_found}
    end
  end

  defp admin_mode_expires_at(conn) do
    case get_session(conn, :admin_mode_expires_at) do
      expires_at when is_integer(expires_at) -> iso(expires_at)
      _none -> nil
    end
  end

  defp iso(unix_seconds), do: unix_seconds |> DateTime.from_unix!() |> DateTime.to_iso8601()
end
