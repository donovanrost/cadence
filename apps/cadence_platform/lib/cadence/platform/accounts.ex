# credo:disable-for-this-file Credo.Check.Refactor.Nesting
defmodule Cadence.Platform.Accounts do
  @moduledoc """
  Platform users, local credentials, memberships, invitations, and browser sessions.
  """

  require Logger

  import Ecto.Query

  alias Cadence.Platform.Accounts.EnvironmentAdminPolicy
  alias Cadence.Platform.Audited
  alias Cadence.Platform.Notifications
  alias Ecto.Changeset

  alias Cadence.Platform.Accounts.{
    AccessEvents,
    AccountEvents,
    AccountSecurity,
    ActorNames,
    Authentication,
    MemberNames,
    MembershipAdministration,
    OrganizationInvitationRow,
    OrganizationMembershipRow,
    Token,
    UserRow
  }

  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership

  alias Cadence.Platform.Accounts.Contracts.{OrganizationInvitation, User}

  alias Cadence.Platform.Notifications.Contracts.Notification
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Repo

  @default_invitation_ttl_seconds 604_800

  @type user_session_context :: Authentication.user_session_context()

  @type issued_user_session :: Authentication.issued_user_session()

  @type organization_access_result ::
          %{
            mode: :granted,
            user: User.t(),
            membership: OrganizationMembership.t()
          }
          | %{
              mode: :invited,
              invitation: OrganizationInvitation.t(),
              invitation_token: binary()
            }

  @spec environment_admin_enabled?() :: boolean()
  defdelegate environment_admin_enabled?(), to: Authentication

  @spec environment_admin_enabled?(EnvironmentAdminPolicy.t()) :: boolean()
  defdelegate environment_admin_enabled?(policy), to: Authentication

  @spec reconcile_environment_admin() :: {:ok, User.t() | nil} | {:error, term()}
  defdelegate reconcile_environment_admin(), to: Authentication

  @spec reconcile_environment_admin(EnvironmentAdminPolicy.t()) ::
          {:ok, User.t() | nil} | {:error, term()}
  defdelegate reconcile_environment_admin(policy), to: Authentication

  @spec sign_in(binary(), binary(), keyword()) :: {:ok, issued_user_session()} | {:error, term()}
  defdelegate sign_in(email, password, opts \\ []), to: Authentication

  @spec login_environment_admin(binary(), binary()) ::
          {:ok, issued_user_session()} | {:error, term()}
  defdelegate login_environment_admin(email, password), to: Authentication

  @spec login_user(binary(), binary()) :: {:ok, issued_user_session()} | {:error, term()}
  defdelegate login_user(email, password), to: Authentication

  @spec verify_user_password(User.t(), binary(), keyword()) ::
          :ok | {:error, :invalid_credentials | {:too_many_attempts, pos_integer()}}
  defdelegate verify_user_password(user, password, opts \\ []), to: Authentication

  @spec authenticate_user_session(binary()) ::
          {:ok, %{user: User.t(), session_context: user_session_context()}} | {:error, term()}
  defdelegate authenticate_user_session(session_token), to: Authentication

  @spec revoke_user_session(binary()) :: :ok
  defdelegate revoke_user_session(session_token), to: Authentication

  @doc "The names this organization may see for `refs` (actor ids or stored actor documents); read them with `ActorRef.ref/2` and `ActorRef.document/2`."
  @spec actor_names(binary() | nil, [binary() | map() | nil]) ::
          Cadence.Platform.Accounts.Contracts.ActorRef.names()
  defdelegate actor_names(organization_id, refs), to: ActorNames, as: :names

  @doc "One actor id as the console's actor for `organization_id` (see `ActorRef`)."
  @spec resolve_actor(binary() | nil, binary()) ::
          Cadence.Platform.Accounts.Contracts.ActorRef.t()
  defdelegate resolve_actor(organization_id, id), to: ActorNames, as: :resolve

  @doc "`%{user_id => display_name | nil}` for every id with an active membership in the organization."
  @spec member_names(binary(), [binary()]) :: %{binary() => binary() | nil}
  def member_names(organization_id, user_ids), do: MemberNames.members(organization_id, user_ids)

  @doc "`%{user_id => display_name}` for the ids with an active membership and a display name."
  @spec member_display_names(binary(), [binary()]) :: %{binary() => binary()}
  def member_display_names(organization_id, user_ids),
    do: MemberNames.display_names(organization_id, user_ids)

  @doc "Names of current and former members, with their state and membership id (the Audit's read)."
  @spec ever_member_names(binary(), [binary()]) :: %{
          binary() => {binary() | nil, :active | :former, binary()}
        }
  def ever_member_names(organization_id, user_ids),
    do: MemberNames.ever_members(organization_id, user_ids)

  @doc "The stored digest of a session token (what sessions are looked up and socket ids are keyed by)."
  @spec token_digest(binary()) :: binary()
  def token_digest(token), do: Token.digest(token)

  @doc "Subscribes the caller to access changes for `user_id` (membership, role, account state)."
  @spec subscribe_access_changes(binary()) :: :ok | {:error, term()}
  def subscribe_access_changes(user_id), do: AccessEvents.subscribe(user_id)

  @doc """
  Account events (sign-ins, password and session changes) of `user_ids` at or after `since` (all
  for nil), newest first.
  """
  @spec list_account_events([binary()], pos_integer(), DateTime.t() | nil) :: [map()]
  def list_account_events(user_ids, limit, since \\ nil),
    do: AccountEvents.list(user_ids, limit, since)

  @doc """
  An organization's access history: its invitations and memberships with who changed them, those
  changed at or after `since` (all for nil).
  """
  @spec access_history(binary(), DateTime.t() | nil) :: %{
          invitations: [map()],
          memberships: [map()]
        }
  def access_history(organization_id, since \\ nil),
    do: MembershipAdministration.access_history(organization_id, since)

  @doc "The ids of everyone who is or was a member of the organization."
  @spec ever_member_ids(binary()) :: [binary()]
  def ever_member_ids(organization_id),
    do: MembershipAdministration.ever_member_ids(organization_id)

  @doc "Changes the user's password; the session of `current_token` stays signed in."
  @spec change_password(User.t(), binary(), map(), keyword()) ::
          {:ok, [binary()]} | {:error, term()}
  def change_password(user, current_token, params, opts \\ []),
    do: AccountSecurity.change_password(user, current_token, params, opts)

  @doc "The user's active sessions, marking the one holding `current_token`."
  @spec list_sessions(binary(), binary()) :: [map()]
  def list_sessions(user_id, current_token),
    do: AccountSecurity.list_sessions(user_id, current_token)

  @doc "Revokes one of the user's sessions (not the current one)."
  @spec revoke_session(binary(), binary(), binary()) ::
          {:ok, %{current: boolean(), token_digest: binary()}} | {:error, :session_not_found}
  def revoke_session(user_id, session_id, current_token),
    do: AccountSecurity.revoke_session(user_id, session_id, current_token)

  @doc "Revokes every session of the user except the one holding `current_token`."
  @spec revoke_other_sessions(binary(), binary()) :: [binary()]
  def revoke_other_sessions(user_id, current_token),
    do: AccountSecurity.revoke_others(user_id, current_token)

  @spec fetch_user(binary()) :: {:ok, User.t()} | {:error, term()}
  def fetch_user(user_id) when is_binary(user_id) do
    case Repo.get(UserRow, user_id) do
      %UserRow{} = row -> {:ok, UserRow.to_domain(row)}
      nil -> {:error, :user_not_found}
    end
  end

  @spec fetch_user_by_email(binary()) :: {:ok, User.t()} | {:error, term()}
  def fetch_user_by_email(email) when is_binary(email) do
    case Repo.get_by(UserRow, email: User.normalize_email(email)) do
      %UserRow{} = row -> {:ok, UserRow.to_domain(row)}
      nil -> {:error, :user_not_found}
    end
  end

  @spec preferred_organization_membership(binary(), binary() | nil) ::
          {:ok, OrganizationMembership.t() | nil}
  def preferred_organization_membership(user_id, current_organization_id \\ nil)
      when is_binary(user_id) do
    membership =
      case current_organization_id do
        organization_id when is_binary(organization_id) ->
          active_membership_query(user_id)
          |> where([row], row.organization_id == ^organization_id)
          |> Repo.one()

        _other ->
          nil
      end

    case membership do
      %OrganizationMembershipRow{} = row ->
        {:ok, OrganizationMembershipRow.to_domain(row)}

      nil ->
        case active_membership_query(user_id) |> limit(1) |> Repo.one() do
          %OrganizationMembershipRow{} = row -> {:ok, OrganizationMembershipRow.to_domain(row)}
          nil -> {:ok, nil}
        end
    end
  end

  @spec fetch_user_membership(binary(), binary()) ::
          {:ok, OrganizationMembership.t()} | {:error, :not_found}
  def fetch_user_membership(user_id, organization_id)
      when is_binary(user_id) and is_binary(organization_id) do
    user_id
    |> active_membership_query()
    |> where([row], row.organization_id == ^organization_id)
    |> Repo.one()
    |> case do
      %OrganizationMembershipRow{} = row -> {:ok, OrganizationMembershipRow.to_domain(row)}
      nil -> {:error, :not_found}
    end
  end

  @spec list_organization_members(binary()) :: [
          %{membership: OrganizationMembership.t(), user: User.t()}
        ]
  def list_organization_members(organization_id) when is_binary(organization_id) do
    OrganizationMembershipRow
    |> join(:inner, [m], u in UserRow, on: m.user_id == u.user_id)
    |> where([m, _u], m.organization_id == ^organization_id and m.lifecycle_state == "active")
    |> order_by([m, _u], asc: m.inserted_at)
    |> select([m, u], {m, u})
    |> Repo.all()
    |> Enum.map(fn {membership_row, user_row} ->
      %{
        membership: OrganizationMembershipRow.to_domain(membership_row),
        user: UserRow.to_domain(user_row)
      }
    end)
  end

  @doc "Active members with join time, for the organization people directory (no credentials)."
  @spec list_member_directory(binary()) :: [map()]
  def list_member_directory(organization_id) when is_binary(organization_id) do
    OrganizationMembershipRow
    |> join(:inner, [m], u in UserRow, on: m.user_id == u.user_id)
    |> where([m, _u], m.organization_id == ^organization_id and m.lifecycle_state == "active")
    |> order_by([m, u], asc: u.display_name, asc: u.email)
    |> select([m, u], %{
      user_id: u.user_id,
      display_name: u.display_name,
      email: u.email,
      role: m.role,
      capabilities: u.capabilities,
      joined_at: m.inserted_at
    })
    |> Repo.all()
  end

  @doc """
  Invitations with inviter names, newest first (no tokens): pending and unexpired, or with
  `include_recent: true` also those decided or lapsed in the last 30 days, with their `status`.
  """
  @spec list_invitation_directory(binary(), keyword()) :: [map()]
  def list_invitation_directory(organization_id, opts \\ []) when is_binary(organization_id) do
    now = DateTime.utc_now()
    # include_recent: also what was decided or lapsed in the last 30 days (the inviter sees
    # "Declined"); without it, live pending invitations only (the already-invited check).
    since = DateTime.add(now, -30, :day)

    OrganizationInvitationRow
    |> join(:left, [i], u in UserRow, on: i.invited_by_user_id == u.user_id)
    |> where([i, _u], i.organization_id == ^organization_id)
    |> then(fn query ->
      if Keyword.get(opts, :include_recent, false),
        do:
          where(
            query,
            [i, _u],
            (i.status == "pending" and i.expires_at > ^since) or
              (i.status != "pending" and i.updated_at > ^since)
          ),
        else: where(query, [i, _u], i.status == "pending" and i.expires_at > ^now)
    end)
    |> order_by([i, _u], desc: i.inserted_at)
    |> select([i, u], %{
      id: i.organization_invitation_id,
      email: i.email,
      role: i.membership_role,
      invited_by_name: u.display_name,
      sent_at: i.inserted_at,
      expires_at: i.expires_at,
      status: i.status,
      decided_at: i.updated_at
    })
    |> Repo.all()
  end

  @doc "Bounded member facts for the platform organization detail; excludes credential columns."
  def page_organization_members(organization_id, after_id) do
    OrganizationMembershipRow
    |> join(:inner, [m], u in UserRow, on: m.user_id == u.user_id)
    |> where([m, _u], m.organization_id == ^organization_id and m.lifecycle_state == "active")
    |> select([m, u], %{
      id: m.organization_membership_id,
      user_id: u.user_id,
      name: u.display_name,
      email: u.email,
      role: m.role,
      user_state: u.lifecycle_state
    })
    |> organization_fact_page(:organization_membership_id, after_id)
  end

  @doc "Bounded pending unexpired invitations without invitation credentials or metadata."
  def page_pending_organization_invitations(organization_id, after_id) do
    now = DateTime.utc_now()

    OrganizationInvitationRow
    |> where(
      [r],
      r.organization_id == ^organization_id and r.status == "pending" and r.expires_at > ^now
    )
    |> select([r], %{
      id: r.organization_invitation_id,
      email: r.email,
      role: r.membership_role,
      grant_platform_admin: r.grant_platform_admin,
      expires_at: r.expires_at
    })
    |> organization_fact_page(:organization_invitation_id, after_id)
  end

  defp organization_fact_page(query, identity_field, after_id) do
    query =
      query
      |> order_by([r], asc: fragment(~s(? COLLATE "C"), field(r, ^identity_field)))
      |> limit(26)

    query =
      if after_id,
        do:
          where(
            query,
            [r],
            fragment(~s(? COLLATE "C" > ? COLLATE "C"), field(r, ^identity_field), ^after_id)
          ),
        else: query

    rows = Repo.all(query)
    entries = Enum.take(rows, 25)
    %{entries: entries, next_after: if(length(rows) > 25, do: List.last(entries).id, else: nil)}
  end

  @doc "Counts active organization memberships using the same user join as the member directory."
  def count_organization_members(organization_id) when is_binary(organization_id) do
    OrganizationMembershipRow
    |> join(:inner, [membership], user in UserRow, on: membership.user_id == user.user_id)
    |> where(
      [membership, _user],
      membership.organization_id == ^organization_id and membership.lifecycle_state == "active"
    )
    |> Repo.aggregate(:count)
  end

  @spec list_pending_invitations(binary()) :: [OrganizationInvitation.t()]
  def list_pending_invitations(organization_id) when is_binary(organization_id) do
    now = DateTime.utc_now()

    OrganizationInvitationRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.status == "pending" and
        row.expires_at > ^now
    )
    |> order_by([row], asc: row.inserted_at)
    |> Repo.all()
    |> Enum.map(&OrganizationInvitationRow.to_domain/1)
  end

  @spec establish_organization_access(binary(), binary(), keyword()) ::
          {:ok, organization_access_result()} | {:error, term()}
  def establish_organization_access(email, organization_id, opts \\ [])
      when is_binary(email) and is_binary(organization_id) and is_list(opts) do
    email
    |> establish_access(organization_id, opts)
    |> Audited.publish_result(organization_id, "access")
  end

  defp establish_access(email, organization_id, opts) do
    membership_role = Keyword.get(opts, :membership_role, :member)
    grant_platform_admin = Keyword.get(opts, :grant_platform_admin, false)
    invited_by_user_id = Keyword.fetch!(opts, :invited_by_user_id)
    display_name = Keyword.get(opts, :display_name)
    membership_metadata = Keyword.get(opts, :membership_metadata, %{})
    invitation_metadata = Keyword.get(opts, :invitation_metadata, %{})
    force_invitation = Keyword.get(opts, :force_invitation, false)

    with {:ok, normalized_email} <- normalize_required_email(email),
         :ok <- validate_membership_role(membership_role) do
      case {Authentication.durable_user_by_email(normalized_email), force_invitation} do
        {{:ok, %User{} = user}, false} ->
          result =
            grant_path(
              Repo,
              user,
              organization_id,
              membership_role,
              grant_platform_admin,
              membership_metadata
            )

          with {:ok, %{mode: :granted, user: granted_user} = success} <- result do
            _ =
              dispatch_access_granted_notification(
                granted_user,
                organization_id,
                membership_role
              )

            {:ok, success}
          end

        {{:ok, %User{} = user}, true} ->
          result =
            invited_path(
              Repo,
              normalized_email,
              organization_id,
              membership_role,
              grant_platform_admin,
              invited_by_user_id,
              display_name,
              invitation_metadata
            )

          with {:ok, %{mode: :invited, invitation: invitation} = success} <- result do
            _ = dispatch_invitation_notification(user, invitation, organization_id)
            {:ok, success}
          end

        {:not_found, _} ->
          result =
            invited_path(
              Repo,
              normalized_email,
              organization_id,
              membership_role,
              grant_platform_admin,
              invited_by_user_id,
              display_name,
              invitation_metadata
            )

          with {:ok, %{mode: :invited, invitation: invitation} = success} <- result do
            case fetch_user_by_email(normalized_email) do
              {:ok, user} ->
                _ = dispatch_invitation_notification(user, invitation, organization_id)

              _ ->
                :ok
            end

            {:ok, success}
          end
      end
    end
  end

  defp grant_path(repo, user, organization_id, membership_role, grant_platform_admin, metadata) do
    repo.transaction(fn ->
      with {:ok, granted_user} <-
             grant_platform_admin_if_requested(repo, user, grant_platform_admin),
           {:ok, membership} <-
             upsert_membership(
               repo,
               granted_user.user_id,
               organization_id,
               membership_role,
               metadata
             ) do
        %{mode: :granted, user: granted_user, membership: membership}
      else
        {:error, reason} -> repo.rollback(reason)
      end
    end)
    |> unwrap_transaction_result()
  end

  defp invited_path(
         repo,
         normalized_email,
         organization_id,
         membership_role,
         grant_platform_admin,
         invited_by_user_id,
         display_name,
         invitation_metadata
       ) do
    repo.transaction(fn ->
      with :ok <- revoke_pending_invitations(repo, normalized_email, organization_id),
           {:ok, %{invitation: invitation, invitation_token: invitation_token}} <-
             insert_invitation(
               repo,
               normalized_email,
               organization_id,
               membership_role,
               grant_platform_admin,
               invited_by_user_id,
               display_name,
               invitation_metadata
             ) do
        %{mode: :invited, invitation: invitation, invitation_token: invitation_token}
      else
        {:error, reason} -> repo.rollback(reason)
      end
    end)
    |> unwrap_transaction_result()
  end

  @spec fetch_organization_invitation(binary()) ::
          {:ok, OrganizationInvitation.t()} | {:error, term()}
  def fetch_organization_invitation(invitation_token) when is_binary(invitation_token) do
    token_digest = Token.digest(invitation_token)

    case Repo.get_by(OrganizationInvitationRow, token_digest: token_digest) do
      nil ->
        {:error, :organization_invitation_not_found}

      %OrganizationInvitationRow{} = row ->
        invitation = OrganizationInvitationRow.to_domain(row)

        cond do
          invitation.status != :pending ->
            {:error, :organization_invitation_unavailable}

          OrganizationInvitation.expired?(invitation) ->
            expire_invitation(row)
            {:error, :organization_invitation_expired}

          true ->
            {:ok, invitation}
        end
    end
  end

  @doc """
  Accepts an invitation by its emailed token and signs the person in.

  - **No account** for the invited email: creates one with `display_name` and `password` (at
    least 12 characters).
  - **An account exists**: `password` must be that account's current password, checked through
    the attempt limit like sign-in (`{:error, :invalid_credentials}` or `{:error,
    {:too_many_attempts, retry_after}}`). The account's password, name and other sessions are
    left alone. A disabled account gets `{:error, :account_disabled}`, and only after a right
    password, so the answer never says whether the account exists or is disabled.

  Options: `ip`, the client's address (attempt limit).
  """
  @spec accept_organization_invitation(binary(), map(), keyword()) ::
          {:ok,
           %{
             user: User.t(),
             membership: OrganizationMembership.t(),
             invitation: OrganizationInvitation.t(),
             session_token: binary(),
             expires_at: DateTime.t(),
             current_organization_id: binary()
           }}
          | {:error, term()}
  def accept_organization_invitation(invitation_token, attrs, opts \\ [])
      when is_binary(invitation_token) and is_map(attrs) do
    with {:ok, invitation} <- fetch_organization_invitation(invitation_token),
         {:ok, account} <- invited_account(invitation, attrs, opts) do
      token_digest = Token.digest(invitation_token)

      Repo.transaction(fn ->
        with {:ok, invitation_row, invitation} <- lock_usable_invitation(Repo, token_digest),
             {:ok, user} <- join_invited_user(Repo, invitation, account),
             {:ok, user} <-
               grant_platform_admin_if_requested(Repo, user, invitation.grant_platform_admin),
             {:ok, membership} <-
               upsert_membership(
                 Repo,
                 user.user_id,
                 invitation.organization_id,
                 invitation.membership_role,
                 %{
                   "accepted_via" => "organization_invitation",
                   "organization_invitation_id" => invitation.organization_invitation_id
                 }
               ),
             {:ok, accepted_invitation} <-
               mark_invitation_accepted(Repo, invitation_row, user.user_id),
             {:ok, issued_session} <-
               Authentication.issue_browser_session(user, membership.organization_id) do
          %{
            user: user,
            membership: membership,
            invitation: accepted_invitation,
            session_token: issued_session.session_token,
            expires_at: issued_session.expires_at,
            current_organization_id: membership.organization_id
          }
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> unwrap_transaction_result()
      |> Audited.publish_result(invitation.organization_id, "access")
    end
  end

  # Who accepts: a new account (validated attrs) or the existing one, proven by its password.
  defp invited_account(%OrganizationInvitation{email: email}, attrs, opts) do
    case Repo.get_by(UserRow, email: email) do
      nil ->
        with {:ok, new_account} <- validate_invitation_acceptance_attrs(attrs),
             do: {:ok, {:new, new_account}}

      %UserRow{} = row ->
        user = UserRow.to_domain(row)
        password = attrs |> Map.get(:password, Map.get(attrs, "password")) |> to_string()

        with :ok <- Authentication.verify_account_password(user, password, opts),
             :ok <- ensure_active_account(user),
             do: {:ok, {:existing, user}}
    end
  end

  defp ensure_active_account(%User{lifecycle_state: :active}), do: :ok
  defp ensure_active_account(%User{}), do: {:error, :account_disabled}

  @spec accept_invitation_as_user(binary(), binary()) ::
          {:ok,
           %{
             membership: OrganizationMembership.t(),
             invitation: OrganizationInvitation.t()
           }}
          | {:error,
             :user_not_found
             | :invitation_not_found
             | :invitation_not_pending
             | :invitation_expired
             | :email_mismatch
             | term()}
  def accept_invitation_as_user(user_id, organization_invitation_id)
      when is_binary(user_id) and is_binary(organization_invitation_id) do
    result =
      Repo.transaction(fn ->
        with {:ok, user} <- fetch_user(user_id),
             {:ok, invitation_row, invitation} <-
               lock_pending_invitation_by_id(Repo, organization_invitation_id),
             :ok <- validate_email_match(user, invitation),
             {:ok, user} <-
               grant_platform_admin_if_requested(Repo, user, invitation.grant_platform_admin),
             {:ok, membership} <-
               upsert_membership(
                 Repo,
                 user.user_id,
                 invitation.organization_id,
                 invitation.membership_role,
                 %{
                   "accepted_via" => "organization_invitation_as_user",
                   "organization_invitation_id" => invitation.organization_invitation_id
                 }
               ),
             {:ok, accepted_invitation} <-
               mark_invitation_accepted(Repo, invitation_row, user.user_id) do
          %{membership: membership, invitation: accepted_invitation}
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
      |> unwrap_transaction_result()

    case result do
      {:ok, %{invitation: invitation}} = success ->
        :ok = Audited.publish(invitation.organization_id, "access")
        _ = mark_related_notifications_read(user_id, invitation.organization_invitation_id)

        Notifications.broadcast(user_id, {:invitation_accepted, invitation})

        success

      error ->
        error
    end
  end

  defp lock_pending_invitation_by_id(repo, invitation_id) when is_binary(invitation_id) do
    row =
      OrganizationInvitationRow
      |> where([row], row.organization_invitation_id == ^invitation_id)
      |> lock("FOR UPDATE")
      |> repo.one()

    case row do
      nil ->
        {:error, :invitation_not_found}

      %OrganizationInvitationRow{} = invitation_row ->
        invitation = OrganizationInvitationRow.to_domain(invitation_row)

        cond do
          invitation.status != :pending ->
            {:error, :invitation_not_pending}

          OrganizationInvitation.expired?(invitation) ->
            expire_locked_invitation(repo, invitation_row, invitation)
            {:error, :invitation_expired}

          true ->
            {:ok, invitation_row, invitation}
        end
    end
  end

  @doc false
  # Shared with `Accounts.InvitationResponses` (L21 decline), so both paths lock and check alike.
  def lock_pending_invitation(repo, invitation_id),
    do: lock_pending_invitation_by_id(repo, invitation_id)

  @doc false
  def invitation_for_user?(%User{} = user, %OrganizationInvitation{} = invitation),
    do: validate_email_match(user, invitation) == :ok

  defdelegate decline_invitation_as_user(user_id, invitation_id),
    to: Cadence.Platform.Accounts.InvitationResponses

  @doc "What an emailed invitation token refers to, in any state (console L5)."
  defdelegate inspect_invitation_token(token),
    to: Cadence.Platform.Accounts.InvitationTokens,
    as: :inspect_token

  defp validate_email_match(%User{email: user_email}, %OrganizationInvitation{email: inv_email}) do
    if User.normalize_email(user_email) == User.normalize_email(inv_email) do
      :ok
    else
      {:error, :email_mismatch}
    end
  end

  defp mark_related_notifications_read(user_id, organization_invitation_id) do
    user_id
    |> Notifications.list_notifications(only_unread: true)
    |> Enum.filter(fn n ->
      n.kind == :organization_invitation and
        n.metadata["organization_invitation_id"] == organization_invitation_id
    end)
    |> Enum.each(fn n ->
      Notifications.mark_notification_read(n.notification_id, user_id)
    end)
  end

  defp dispatch_access_granted_notification(%User{} = user, organization_id, role) do
    case Organizations.fetch_organization(organization_id) do
      {:ok, organization} ->
        notification =
          Notification.new(%{
            user_id: user.user_id,
            kind: :organization_access_granted,
            title: "You were added to #{organization.display_name}",
            body: "As #{humanize_role(role)}",
            metadata: %{
              "organization_id" => organization_id,
              "organization_display_name" => organization.display_name,
              "membership_role" => Atom.to_string(role)
            }
          })

        case Notifications.persist_notification(notification) do
          {:ok, _} = ok ->
            ok

          {:error, reason} = error ->
            Logger.warning(
              "failed to dispatch :organization_access_granted notification: #{inspect(reason)}"
            )

            error
        end

      {:error, reason} ->
        Logger.warning(
          "failed to dispatch :organization_access_granted notification: org not found: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  defp dispatch_invitation_notification(%User{} = user, invitation, organization_id) do
    case Organizations.fetch_organization(organization_id) do
      {:ok, organization} ->
        notification =
          Notification.new(%{
            user_id: user.user_id,
            kind: :organization_invitation,
            title: "Invitation to join #{organization.display_name}",
            body: "As #{humanize_role(invitation.membership_role)}",
            metadata: %{
              "organization_invitation_id" => invitation.organization_invitation_id,
              "organization_id" => organization_id,
              "organization_display_name" => organization.display_name,
              "membership_role" => Atom.to_string(invitation.membership_role),
              "expires_at" => DateTime.to_iso8601(invitation.expires_at)
            }
          })

        case Notifications.persist_notification(notification) do
          {:ok, _} = ok ->
            ok

          {:error, reason} = error ->
            Logger.warning(
              "failed to dispatch :organization_invitation notification: #{inspect(reason)}"
            )

            error
        end

      {:error, reason} ->
        Logger.warning(
          "failed to dispatch :organization_invitation notification: org not found: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  defp grant_platform_admin_if_requested(repo, %User{} = user, true) do
    updated_user = %User{user | capabilities: add_platform_admin_capability(user.capabilities)}
    Authentication.upsert_user(repo, updated_user)
  end

  defp grant_platform_admin_if_requested(_repo, %User{} = user, false), do: {:ok, user}

  defp add_platform_admin_capability(capabilities) when is_list(capabilities) do
    capabilities
    |> List.wrap()
    |> Kernel.++([:platform_admin])
    |> Enum.uniq()
  end

  defp upsert_membership(repo, user_id, organization_id, role, metadata)
       when is_binary(user_id) and is_binary(organization_id) and is_map(metadata) do
    membership =
      OrganizationMembership.new(%{
        user_id: user_id,
        organization_id: organization_id,
        role: role,
        lifecycle_state: :active,
        metadata: metadata
      })

    case repo.get_by(OrganizationMembershipRow,
           user_id: user_id,
           organization_id: organization_id
         ) do
      nil ->
        case repo.insert(OrganizationMembershipRow.changeset(membership)) do
          {:ok, %OrganizationMembershipRow{} = row} ->
            {:ok, OrganizationMembershipRow.to_domain(row)}

          {:error, %Changeset{} = changeset} ->
            {:error, changeset}
        end

      %OrganizationMembershipRow{} = row ->
        case repo.update(
               OrganizationMembershipRow.update_changeset(row, %{
                 role: Atom.to_string(membership.role),
                 lifecycle_state: Atom.to_string(membership.lifecycle_state),
                 metadata: membership.metadata
               })
             ) do
          {:ok, %OrganizationMembershipRow{} = updated_row} ->
            {:ok, OrganizationMembershipRow.to_domain(updated_row)}

          {:error, %Changeset{} = changeset} ->
            {:error, changeset}
        end
    end
  end

  defp active_membership_query(user_id) when is_binary(user_id) do
    OrganizationMembershipRow
    |> where(
      [row],
      row.user_id == ^user_id and row.lifecycle_state == ^Atom.to_string(:active)
    )
    |> order_by([row], asc: row.inserted_at, asc: row.organization_id)
  end

  defp insert_invitation(
         repo,
         email,
         organization_id,
         membership_role,
         grant_platform_admin,
         invited_by_user_id,
         display_name,
         metadata
       ) do
    invitation_token = Token.generate()

    expires_at =
      DateTime.utc_now()
      |> DateTime.add(invitation_ttl_seconds(), :second)

    invitation =
      OrganizationInvitation.new(%{
        organization_id: organization_id,
        email: email,
        display_name: display_name,
        membership_role: membership_role,
        grant_platform_admin: grant_platform_admin,
        status: :pending,
        token_digest: Token.digest(invitation_token),
        token_hint: Token.hint(invitation_token),
        expires_at: expires_at,
        invited_by_user_id: invited_by_user_id,
        metadata: metadata
      })

    case repo.insert(OrganizationInvitationRow.changeset(invitation)) do
      {:ok, %OrganizationInvitationRow{} = row} ->
        {:ok,
         %{
           invitation: OrganizationInvitationRow.to_domain(row),
           invitation_token: invitation_token
         }}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  defp revoke_pending_invitations(repo, email, organization_id)
       when is_binary(email) and is_binary(organization_id) do
    OrganizationInvitationRow
    |> where(
      [row],
      row.email == ^email and row.organization_id == ^organization_id and row.status == "pending"
    )
    |> repo.update_all(set: [status: "revoked"])

    :ok
  end

  defp validate_membership_role(role) do
    if role in OrganizationMembership.roles() do
      :ok
    else
      {:error, :invalid_organization_role}
    end
  end

  defp normalize_required_email(email) when is_binary(email) do
    case User.normalize_email(email) do
      nil -> {:error, {:invalid_param, "email", :required}}
      "" -> {:error, {:invalid_param, "email", :required}}
      normalized_email -> {:ok, normalized_email}
    end
  end

  defp validate_invitation_acceptance_attrs(attrs) when is_map(attrs) do
    display_name =
      attrs
      |> Map.get(:display_name, Map.get(attrs, "display_name"))
      |> present_string()

    password =
      attrs
      |> Map.get(:password, Map.get(attrs, "password"))
      |> present_string()

    cond do
      is_nil(display_name) ->
        {:error, {:invalid_param, "display_name", :required}}

      is_nil(password) ->
        {:error, {:invalid_param, "password", :required}}

      String.length(password) < 12 ->
        {:error, {:invalid_param, "password", :too_short}}

      true ->
        {:ok, %{display_name: display_name, password: password}}
    end
  end

  defp lock_usable_invitation(repo, token_digest) when is_binary(token_digest) do
    row =
      OrganizationInvitationRow
      |> where([row], row.token_digest == ^token_digest)
      |> lock("FOR UPDATE")
      |> repo.one()

    case row do
      nil ->
        {:error, :organization_invitation_not_found}

      %OrganizationInvitationRow{} = invitation_row ->
        invitation = OrganizationInvitationRow.to_domain(invitation_row)

        cond do
          invitation.status != :pending ->
            {:error, :organization_invitation_unavailable}

          OrganizationInvitation.expired?(invitation) ->
            expire_locked_invitation(repo, invitation_row, invitation)

          true ->
            {:ok, invitation_row, invitation}
        end
    end
  end

  defp join_invited_user(repo, %OrganizationInvitation{email: email}, {:new, acceptance_attrs}) do
    # Someone created the account since the password check: start over rather than overwrite it.
    if repo.get_by(UserRow, email: email) do
      {:error, :organization_invitation_unavailable}
    else
      user =
        User.new(%{
          email: email,
          display_name: acceptance_attrs.display_name,
          capabilities: [],
          confirmed_at: DateTime.utc_now(),
          lifecycle_state: :active,
          metadata: %{}
        })

      with {:ok, user} <- Authentication.upsert_user(repo, user),
           :ok <-
             Authentication.upsert_password_credential(
               repo,
               user.user_id,
               acceptance_attrs.password,
               %{}
             ),
           do: {:ok, user}
    end
  end

  # The emailed token proves the address, so an unconfirmed account becomes confirmed; nothing
  # else about the account changes.
  defp join_invited_user(
         _repo,
         _invitation,
         {:existing, %User{confirmed_at: %DateTime{}} = user}
       ),
       do: {:ok, user}

  defp join_invited_user(repo, _invitation, {:existing, %User{} = user}),
    do: Authentication.upsert_user(repo, %User{user | confirmed_at: DateTime.utc_now()})

  defp mark_invitation_accepted(repo, %OrganizationInvitationRow{} = row, accepted_by_user_id)
       when is_binary(accepted_by_user_id) do
    accepted_at = DateTime.utc_now()

    case repo.update(
           OrganizationInvitationRow.update_changeset(row, %{
             status: Atom.to_string(:accepted),
             membership_role: row.membership_role,
             grant_platform_admin: row.grant_platform_admin,
             expires_at: row.expires_at,
             accepted_by_user_id: accepted_by_user_id,
             accepted_at: accepted_at,
             metadata: row.metadata
           })
         ) do
      {:ok, %OrganizationInvitationRow{} = updated_row} ->
        {:ok, OrganizationInvitationRow.to_domain(updated_row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  defp expire_invitation(%OrganizationInvitationRow{} = row) do
    Repo.update(
      OrganizationInvitationRow.update_changeset(row, %{
        status: Atom.to_string(:expired),
        expires_at: row.expires_at,
        membership_role: row.membership_role,
        grant_platform_admin: row.grant_platform_admin,
        metadata: row.metadata
      })
    )

    :ok
  end

  defp expire_locked_invitation(repo, %OrganizationInvitationRow{} = invitation_row, invitation) do
    case repo.update(
           OrganizationInvitationRow.update_changeset(invitation_row, %{
             membership_role: invitation_row.membership_role,
             grant_platform_admin: invitation_row.grant_platform_admin,
             status: Atom.to_string(:expired),
             expires_at: invitation.expires_at,
             metadata: invitation.metadata
           })
         ) do
      {:ok, _row} -> {:error, :organization_invitation_expired}
      {:error, %Changeset{} = changeset} -> {:error, changeset}
    end
  end

  defp invitation_ttl_seconds do
    Application.get_env(
      :cadence_platform,
      :organization_invitation_ttl_seconds,
      @default_invitation_ttl_seconds
    )
  end

  defp unwrap_transaction_result({:ok, result}), do: {:ok, result}
  defp unwrap_transaction_result({:error, reason}), do: {:error, reason}

  defp humanize_role(role) when is_atom(role) do
    role
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp present_string(nil), do: nil

  defp present_string(value) when is_binary(value) do
    trimmed_value = String.trim(value)
    if trimmed_value == "", do: nil, else: trimmed_value
  end

  defp present_string(_other), do: nil

  @doc "Counts pending unexpired invitations for the active persisted recipient independently of notification state."
  def count_pending_invitations_for_user(user_id) when is_binary(user_id) do
    now = DateTime.utc_now()

    OrganizationInvitationRow
    |> join(:inner, [i], u in UserRow, on: u.email == i.email)
    |> where(
      [i, u],
      u.user_id == ^user_id and u.lifecycle_state == "active" and i.status == "pending" and
        i.expires_at > ^now
    )
    |> Repo.aggregate(:count, :organization_invitation_id)
  end

  @doc "Reads invitation status for the current email or the durable accepting recipient."
  def invitation_statuses_for_user(%User{} = user, ids) when is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      OrganizationInvitationRow
      |> where(
        [i],
        i.organization_invitation_id in ^chunk and
          (i.email == ^user.email or
             (i.status == "accepted" and i.accepted_by_user_id == ^user.user_id))
      )
      |> select(
        [i],
        {i.organization_invitation_id,
         %{
           status: i.status,
           expires_at: i.expires_at,
           accepted_by_user_id: i.accepted_by_user_id
         }}
      )
      |> Repo.all()
    end)
    |> Map.new()
  end

  @doc """
  Hands an invitation and its token to the configured delivery adapter
  (`Cadence.Platform.Accounts.Contracts.InvitationDelivery`).
  """
  @spec deliver_invitation(struct(), struct(), binary()) :: {:ok, term()} | {:error, term()}
  def deliver_invitation(invitation, organization, token) do
    case Application.get_env(:cadence_platform, :organization_invitation_delivery) do
      adapter when is_atom(adapter) and not is_nil(adapter) ->
        adapter.deliver(invitation, organization, token)

      _ ->
        {:error, :invitation_delivery_unavailable}
    end
  end
end
