defmodule Cadence.Platform.OrganizationPeople.ServiceIdentityAdministration do
  @moduledoc """
  Service identity writes for the console's People page (O6): create, rotate the key, revoke.
  Organization admins who are people only (`:manage_service_identities`; a service identity is
  refused, #281), and the issuer or rotator holds every capability the identity has.

  The API token is returned **once**, by create and rotate, and never again: Cadence stores
  only its digest. Rotating invalidates the old token immediately; revoking disables the
  identity, so its token stops authenticating and it leaves the directory.

  Capabilities: `organization_admin` (all missions; no `mission_id`) or `mission_admin` (one
  mission; `mission_id` required).
  """

  import Cadence.Platform.Params, only: [blank_to_nil: 1]
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Auth

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Auth.{ServiceAccountability, ServiceIdentity, ServiceIdentityKeys}
  alias Cadence.Platform.Policy

  alias Cadence.Platform.Missions

  @capabilities %{"organization_admin" => :organization_admin, "mission_admin" => :mission_admin}

  @spec create(Scope.t(), binary(), map()) :: {:ok, map()} | {:error, term()}
  def create(%Scope{} = scope, organization_id, params) do
    with :ok <- authorize(scope, organization_id),
         {:ok, attrs} <- validate(organization_id, params),
         :ok <- Policy.ensure_holds_capabilities(scope, attrs.capabilities),
         {:ok, %{service_identity: identity, api_token: token}} <-
           Auth.issue_service_identity(
             ServiceIdentity.new(Map.put(attrs, :organization_id, organization_id)),
             scope
           ) do
      {:ok, issued(identity, token)}
    end
  end

  @spec rotate(Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def rotate(%Scope{} = scope, organization_id, service_identity_id) do
    with :ok <- authorize(scope, organization_id),
         {:ok, identity} <- Auth.fetch_service_identity(organization_id, service_identity_id),
         :ok <- Policy.ensure_holds_capabilities(scope, identity.capabilities),
         {:ok, %{service_identity: identity, api_token: token}} <-
           ServiceIdentityKeys.rotate(organization_id, service_identity_id, scope) do
      {:ok, issued(identity, token)}
    end
  end

  @spec revoke(Scope.t(), binary(), binary()) :: :ok | {:error, term()}
  def revoke(%Scope{} = scope, organization_id, service_identity_id) do
    with :ok <- authorize(scope, organization_id),
         {:ok, _identity} <- ServiceIdentityKeys.disable(organization_id, service_identity_id) do
      :ok
    end
  end

  defp issued(identity, token),
    do: %{
      service_identity: %{
        id: identity.service_identity_id,
        name: identity.display_name,
        capabilities: Enum.map(identity.capabilities, &Atom.to_string/1),
        mission_id: identity.mission_id
      },
      # Shown once: Cadence keeps only its digest.
      api_token: token
    }

  @doc """
  Records people as accountable for a service identity (#280): its acts then count as theirs,
  and as the recording admin's, for approvals. Org admins only, people only; each named person
  must be an active member of the organization. The rows are the audit (who, whom, when).
  """
  @spec record_accountable(Scope.t(), binary(), binary(), map()) :: :ok | {:error, term()}
  def record_accountable(%Scope{} = scope, organization_id, service_identity_id, params) do
    user_ids = params |> Map.get("user_ids", []) |> List.wrap()

    with :ok <- authorize(scope, organization_id),
         :ok <- members(organization_id, user_ids) do
      ServiceAccountability.attribute(scope, organization_id, service_identity_id, user_ids)
    end
  end

  defp members(organization_id, user_ids) do
    if Enum.all?(user_ids, &member?(organization_id, &1)),
      do: :ok,
      else: {:error, {:invalid, %{user_ids: "must be people in this organization"}}}
  end

  defp member?(organization_id, user_id) when is_binary(user_id) and user_id != "",
    do: match?({:ok, _}, Accounts.fetch_user_membership(user_id, organization_id))

  defp member?(_organization_id, _user_id), do: false

  defp validate(organization_id, params) do
    name = params |> Map.get("name", "") |> to_string() |> String.trim()
    mission_id = blank_to_nil(params["mission_id"])
    capabilities = List.wrap(params["capabilities"])

    with :ok <- name(name),
         {:ok, capabilities} <- capabilities(capabilities, mission_id),
         :ok <- mission(organization_id, mission_id) do
      {:ok, %{display_name: name, mission_id: mission_id, capabilities: capabilities}}
    end
  end

  defp name(name) when byte_size(name) in 1..120, do: :ok
  defp name(_name), do: {:error, {:invalid, %{name: "is required (1-120 characters)"}}}

  defp capabilities(values, mission_id) do
    parsed = Enum.map(values, &Map.get(@capabilities, &1))

    cond do
      values == [] or Enum.any?(parsed, &is_nil/1) ->
        {:error, {:invalid, %{capabilities: "choose organization_admin or mission_admin"}}}

      :mission_admin in parsed and is_nil(mission_id) ->
        {:error, {:invalid, %{mission_id: "is required for mission_admin"}}}

      :organization_admin in parsed and mission_id != nil ->
        {:error, {:invalid, %{mission_id: "must be empty for organization_admin (all missions)"}}}

      true ->
        {:ok, Enum.uniq(parsed)}
    end
  end

  defp mission(_organization_id, nil), do: :ok

  defp mission(organization_id, mission_id) do
    case Missions.fetch_mission(organization_id, mission_id) do
      {:ok, _mission} -> :ok
      _missing -> {:error, {:invalid, %{mission_id: "isn't a mission of this organization"}}}
    end
  end

  defp authorize(scope, organization_id),
    do: Policy.authorize(scope, :manage_service_identities, %{organization_id: organization_id})
end
