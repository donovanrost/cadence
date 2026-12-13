defmodule Cadence.Platform.Auth do
  @moduledoc """
  Browser and service authentication for Cadence actors.
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Accounts.EnvironmentAdminPolicy
  alias Cadence.Platform.Accounts.OrganizationInvitation
  alias Cadence.Platform.Accounts.OrganizationMembership
  alias Cadence.Platform.Accounts.User

  alias Cadence.Platform.Auth.{
    Policy,
    Scope,
    ServiceAccountability,
    ServiceAccountableRow,
    ServiceIdentity,
    ServiceIdentityRow
  }

  alias Cadence.Platform.Missions
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Repo
  alias Ecto.Changeset

  @type issued_service_identity :: %{
          service_identity: ServiceIdentity.t(),
          api_token: binary()
        }

  @doc """
  Issues a service identity on behalf of `issued_by`, the acting scope. Its actor is recorded as
  accountable for the identity in the same transaction (#280, `ServiceAccountability`).
  """
  @spec issue_service_identity(ServiceIdentity.t(), Scope.t()) ::
          {:ok, issued_service_identity()} | {:error, term()}
  def issue_service_identity(%ServiceIdentity{} = service_identity, %Scope{} = issued_by) do
    api_token = generate_api_token()

    with :ok <- validate_service_identity_scope(service_identity) do
      persist_service_identity(service_identity, api_token, issued_by)
    end
  end

  @spec authenticate_api_token(binary()) :: {:ok, Scope.t()} | {:error, term()}
  def authenticate_api_token(api_token) when is_binary(api_token) do
    token_digest = digest_api_token(api_token)

    service_identity_row =
      ServiceIdentityRow
      |> where(
        [service_identity_row],
        service_identity_row.token_digest == ^token_digest and
          service_identity_row.lifecycle_state == "active"
      )
      |> Repo.one()

    case service_identity_row do
      %ServiceIdentityRow{} = row ->
        with {:ok, organization} <- Organizations.fetch_organization(row.organization_id),
             {:ok, mission} <- fetch_scope_mission(row),
             service_identity <- ServiceIdentityRow.to_domain(row) do
          {:ok,
           Scope.new(%{
             organization_id: organization.organization_id,
             organization: organization,
             mission: mission,
             service_identity: service_identity
           })}
        else
          {:error, reason} -> {:error, reason}
        end

      nil ->
        {:error, :unauthenticated}
    end
  end

  @spec authenticate_browser_session(binary(), keyword()) ::
          {:ok, Scope.t()} | {:error, term()}
  def authenticate_browser_session(session_token, opts \\ [])
      when is_binary(session_token) and is_list(opts) do
    with {:ok, %{user: user, session_context: :browser}} <-
           Accounts.authenticate_user_session(session_token),
         admin_mode? <- Keyword.get(opts, :admin_mode?, false),
         {:ok, organization_membership, organization} <-
           browser_organization_context(
             user,
             Keyword.get(opts, :current_organization_id),
             admin_mode?
           ) do
      {:ok,
       Scope.new(%{
         user: user,
         organization_id: organization && organization.organization_id,
         organization: organization,
         organization_membership: organization_membership,
         admin_mode?: admin_mode?
       })}
    end
  end

  @doc "Throttled per account and address (`ip:` option); see `Cadence.Platform.Accounts.AttemptLimit`."
  @spec sign_in(binary(), binary(), keyword()) ::
          {:ok, Accounts.issued_user_session()} | {:error, term()}
  def sign_in(email, password, opts \\ []) when is_binary(email) and is_binary(password) do
    Accounts.sign_in(email, password, opts)
  end

  @spec login_environment_admin(binary(), binary()) ::
          {:ok, Accounts.issued_user_session()} | {:error, term()}
  def login_environment_admin(email, password)
      when is_binary(email) and is_binary(password) do
    Accounts.login_environment_admin(email, password)
  end

  @spec login_user(binary(), binary()) :: {:ok, Accounts.issued_user_session()} | {:error, term()}
  def login_user(email, password) when is_binary(email) and is_binary(password) do
    Accounts.login_user(email, password)
  end

  @spec verify_user_password(User.t(), binary(), keyword()) ::
          :ok | {:error, :invalid_credentials | {:too_many_attempts, pos_integer()}}
  def verify_user_password(%User{} = user, password, opts \\ [])
      when is_binary(password) do
    Accounts.verify_user_password(user, password, opts)
  end

  @spec reconcile_environment_admin() ::
          {:ok, User.t() | nil} | {:error, term()}
  def reconcile_environment_admin do
    Accounts.reconcile_environment_admin()
  end

  @spec reconcile_environment_admin(EnvironmentAdminPolicy.t()) ::
          {:ok, User.t() | nil} | {:error, term()}
  def reconcile_environment_admin(%EnvironmentAdminPolicy{} = policy) do
    Accounts.reconcile_environment_admin(policy)
  end

  @spec revoke_user_session(binary()) :: :ok
  def revoke_user_session(session_token) when is_binary(session_token) do
    Accounts.revoke_user_session(session_token)
  end

  @spec fetch_organization_invitation(binary()) ::
          {:ok, OrganizationInvitation.t()} | {:error, term()}
  def fetch_organization_invitation(invitation_token) when is_binary(invitation_token) do
    Accounts.fetch_organization_invitation(invitation_token)
  end

  @spec accept_organization_invitation(binary(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def accept_organization_invitation(invitation_token, attrs, opts \\ [])
      when is_binary(invitation_token) and is_map(attrs) do
    Accounts.accept_organization_invitation(invitation_token, attrs, opts)
  end

  defp browser_organization_context(user, organization_id, true)
       when is_binary(organization_id) do
    case Organizations.fetch_organization(organization_id) do
      {:ok, organization} ->
        organization_membership =
          case Accounts.fetch_user_membership(user.user_id, organization_id) do
            {:ok, %OrganizationMembership{} = membership} -> membership
            {:error, :not_found} -> nil
          end

        {:ok, organization_membership, organization}

      {:error, :organization_not_found} ->
        default_browser_organization_context(user)
    end
  end

  defp browser_organization_context(user, organization_id, _admin_mode?) do
    with {:ok, organization_membership} <-
           Accounts.preferred_organization_membership(user.user_id, organization_id),
         {:ok, organization} <- fetch_scope_organization(organization_membership) do
      {:ok, organization_membership, organization}
    end
  end

  defp default_browser_organization_context(user) do
    browser_organization_context(user, nil, false)
  end

  defp fetch_scope_organization(nil), do: {:ok, nil}

  defp fetch_scope_organization(%OrganizationMembership{} = organization_membership) do
    Organizations.fetch_organization(organization_membership.organization_id)
  end

  defp persist_service_identity(%ServiceIdentity{} = service_identity, api_token, issued_by) do
    case Repo.transaction(fn ->
           insert_service_identity_or_rollback(service_identity, api_token, issued_by)
         end) do
      {:ok, result} -> {:ok, result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert_service_identity_or_rollback(service_identity, api_token, issued_by) do
    with {:ok, persisted} <- insert_service_identity(Repo, service_identity, api_token),
         :ok <-
           ServiceAccountability.record(
             persisted.organization_id,
             persisted.service_identity_id,
             :issued,
             issued_by
           ) do
      %{service_identity: persisted, api_token: api_token}
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @spec fetch_service_identity(binary(), binary()) ::
          {:ok, ServiceIdentity.t()} | {:error, term()}
  def fetch_service_identity(organization_id, service_identity_id)
      when is_binary(organization_id) and is_binary(service_identity_id) do
    service_identity_row =
      ServiceIdentityRow
      |> where(
        [service_identity_row],
        service_identity_row.organization_id == ^organization_id and
          service_identity_row.service_identity_id == ^service_identity_id
      )
      |> Repo.one()

    case service_identity_row do
      %ServiceIdentityRow{} = row -> {:ok, ServiceIdentityRow.to_domain(row)}
      nil -> {:error, :service_identity_not_found}
    end
  end

  @spec list_service_identities(binary(), keyword()) :: [ServiceIdentity.t()]
  def list_service_identities(organization_id, opts \\ [])
      when is_binary(organization_id) and is_list(opts) do
    mission_id = Keyword.get(opts, :mission_id)

    ServiceIdentityRow
    |> where([service_identity_row], service_identity_row.organization_id == ^organization_id)
    |> maybe_where_mission_id(mission_id)
    |> order_by([service_identity_row], asc: service_identity_row.display_name)
    |> Repo.all()
    |> Enum.map(&ServiceIdentityRow.to_domain/1)
  end

  @doc """
  Which of `ids` are service identities, in any organization (#472: so a shared actor read can
  say "a service" for another organization's identity without naming it or sending its id).
  """
  @spec service_identity_ids([binary()]) :: MapSet.t(binary())
  def service_identity_ids([]), do: MapSet.new()

  def service_identity_ids(ids) when is_list(ids) do
    ServiceIdentityRow
    |> where([r], r.service_identity_id in ^Enum.uniq(ids))
    |> select([r], r.service_identity_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  `%{service_identity_id => display_name}` for the ids that belong to `organization_id` and have a
  display name; another organization's identity is left out (mms-security 11-19, #146).
  """
  @spec service_identity_names(binary(), [binary()]) :: %{binary() => binary()}
  def service_identity_names(_organization_id, []), do: %{}

  def service_identity_names(organization_id, ids)
      when is_binary(organization_id) and is_list(ids) do
    ServiceIdentityRow
    |> where(
      [r],
      r.organization_id == ^organization_id and r.service_identity_id in ^Enum.uniq(ids) and
        not is_nil(r.display_name) and r.display_name != ""
    )
    |> select([r], {r.service_identity_id, r.display_name})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  `%{service_identity_id => display_name | nil}` for the ids that belong to `organization_id`,
  a nameless one included (nil). Another organization's identity is left out (#471).
  """
  @spec organization_service_identities(binary(), [binary()]) :: %{binary() => binary() | nil}
  def organization_service_identities(_organization_id, []), do: %{}

  def organization_service_identities(organization_id, ids)
      when is_binary(organization_id) and is_list(ids) do
    ServiceIdentityRow
    |> where(
      [r],
      r.organization_id == ^organization_id and r.service_identity_id in ^Enum.uniq(ids)
    )
    |> select([r], {r.service_identity_id, r.display_name})
    |> Repo.all()
    |> Map.new(fn {id, name} -> {id, if(is_binary(name) and name != "", do: name)} end)
  end

  @doc "Active service identities with key creation time (no token material), by name."
  @spec list_service_identity_directory(binary()) :: [map()]
  def list_service_identity_directory(organization_id) when is_binary(organization_id) do
    ServiceIdentityRow
    |> where([r], r.organization_id == ^organization_id and r.lifecycle_state == "active")
    |> order_by([r], asc: r.display_name)
    |> select([r], %{
      id: r.service_identity_id,
      name: r.display_name,
      mission_id: r.mission_id,
      capabilities: r.capabilities,
      # Rotation records its time (ServiceIdentityKeys); otherwise the key is the original.
      key_created_at:
        type(
          fragment(
            "coalesce((?->'value'->>'key_rotated_at')::timestamp, ?)",
            r.metadata,
            r.inserted_at
          ),
          :utc_datetime_usec
        )
    })
    |> Repo.all()
  end

  @doc """
  Active service identities for the platform admin area, newest first, optionally for one
  organization, each with its organization, mission and the user who issued it.
  """
  @spec list_service_identity_views(binary() | nil, pos_integer()) :: [map()]
  def list_service_identity_views(organization_id, limit) do
    organization_id
    |> active_identities_query()
    |> limit(^limit)
    |> Repo.all()
    |> service_identity_views()
  end

  @doc "One active service identity of the organization in the list's shape, or nil."
  @spec fetch_service_identity_view(binary(), binary()) :: map() | nil
  def fetch_service_identity_view(organization_id, id)
      when is_binary(organization_id) and organization_id != "" and is_binary(id) do
    organization_id
    |> active_identities_query()
    |> where([s], s.service_identity_id == ^id)
    |> Repo.all()
    |> service_identity_views()
    |> List.first()
  end

  def fetch_service_identity_view(_organization_id, _id), do: nil

  defp active_identities_query(organization_id) do
    ServiceIdentityRow
    |> where([s], s.lifecycle_state == "active")
    |> then(fn query ->
      if is_binary(organization_id) and organization_id != "",
        do: where(query, [s], s.organization_id == ^organization_id),
        else: query
    end)
    # The issuer the server recorded (#280), never the client-writable metadata.
    |> join(:left, [s], a in ServiceAccountableRow,
      on:
        a.organization_id == s.organization_id and
          a.service_identity_id == s.service_identity_id and a.event == "issued" and
          a.actor_kind == "user"
    )
    |> order_by([s], desc: s.inserted_at, desc: s.service_identity_id)
    |> select([s, a], {s, a.user_id})
  end

  defp service_identity_views(found) do
    organizations =
      found
      |> Enum.map(fn {s, _} -> s.organization_id end)
      |> Enum.uniq()
      |> Organizations.display_names()

    missions =
      found
      |> Enum.map(fn {s, _} -> s.mission_id end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Missions.display_names()

    for {s, issued_by} <- found,
        Map.has_key?(organizations, s.organization_id) do
      %{
        id: s.service_identity_id,
        name: s.display_name,
        organization: %{id: s.organization_id, name: organizations[s.organization_id]},
        capabilities: s.capabilities,
        mission: s.mission_id && %{id: s.mission_id, name: missions[s.mission_id]},
        created_at: s.inserted_at,
        created_by_id: issued_by
      }
    end
  end

  @doc "Bounded active mission identity choices; credential material is never projected."
  def list_service_identity_choices(%Scope{} = scope, mission_id, page)
      when is_integer(page) and page in 1..1_000_000 do
    with :ok <-
           Policy.authorize(scope, :manage_automation_grants, %{
             organization_id: scope.organization_id
           }),
         true <- is_nil(scope.mission_id) or scope.mission_id == mission_id do
      rows =
        ServiceIdentityRow
        |> where(
          [r],
          r.organization_id == ^scope.organization_id and r.mission_id == ^mission_id and
            r.lifecycle_state == "active"
        )
        |> order_by([r], asc: r.display_name, asc: r.service_identity_id)
        |> offset(^((page - 1) * 25))
        |> limit(26)
        |> select([r], %{id: r.service_identity_id, name: r.display_name})
        |> Repo.all()

      {:ok, %{page: page, more: length(rows) > 25, entries: Enum.take(rows, 25)}}
    else
      _ -> {:error, :forbidden}
    end
  end

  defp validate_service_identity_scope(%ServiceIdentity{} = service_identity) do
    with {:ok, _organization} <-
           Organizations.fetch_organization(service_identity.organization_id),
         {:ok, _mission_or_nil} <- validate_service_identity_mission(service_identity) do
      :ok
    end
  end

  defp validate_service_identity_mission(%ServiceIdentity{mission_id: nil}), do: {:ok, nil}

  defp validate_service_identity_mission(%ServiceIdentity{} = service_identity) do
    Missions.fetch_mission(service_identity.organization_id, service_identity.mission_id)
  end

  defp insert_service_identity(repo, %ServiceIdentity{} = service_identity, api_token) do
    with :ok <- validate_service_identity_scope(service_identity) do
      case repo.insert(ServiceIdentityRow.changeset(service_identity, api_token)) do
        {:ok, %ServiceIdentityRow{} = row} ->
          {:ok, ServiceIdentityRow.to_domain(row)}

        {:error, %Changeset{} = changeset} ->
          {:error, changeset}
      end
    end
  end

  defp fetch_scope_mission(%ServiceIdentityRow{mission_id: nil}), do: {:ok, nil}

  defp fetch_scope_mission(%ServiceIdentityRow{} = row) do
    Missions.fetch_mission(row.organization_id, row.mission_id)
  end

  defp maybe_where_mission_id(query, nil), do: query

  defp maybe_where_mission_id(query, mission_id) when is_binary(mission_id) do
    where(query, [service_identity_row], service_identity_row.mission_id == ^mission_id)
  end

  defp generate_api_token do
    32
    |> :crypto.strong_rand_bytes()
    |> Base.url_encode64(padding: false)
  end

  defp digest_api_token(api_token) when is_binary(api_token) do
    :sha256
    |> :crypto.hash(api_token)
    |> Base.encode16(case: :lower)
  end
end
