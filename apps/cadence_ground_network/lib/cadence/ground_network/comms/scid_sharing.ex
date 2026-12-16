defmodule Cadence.GroundNetwork.Comms.ScidSharing do
  @moduledoc """
  Which other missions of the organization fly a SCID through a provider account this mission
  also uses (the same-SCID HOLD, ux U81 §1): a provider's stations route by SCID, so they can't
  tell the two spacecraft's uplinks apart. Never across organizations.

  A mission "uses" an account when any of its non-archived providers is on it, whether or not a
  transport selects that provider today (lead: over-counting is fine for a warning; a transport
  can only pick one of its own mission's providers). Asked through
  `Cadence.Fleet.ActivationParticipants.uses/4` for `{:scid, scids}`.
  """

  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.{ProviderAccounts, ProviderSetup}

  @type account :: %{id: binary(), name: binary() | nil}
  @type shared :: %{mission_id: binary(), provider_accounts: [account()]}

  @doc """
  Per SCID, the other missions (by id) and the provider accounts each shares with `mission_id`:
  `%{scid => [shared]}`, a SCID nobody shares left out. The reads are one for the SCIDs, one for
  this mission's accounts, and one pair per other mission and per account found, however many
  SCIDs and spacecraft ask (#1049).
  """
  @spec shared_many(binary(), binary(), [non_neg_integer()]) :: %{non_neg_integer() => [shared()]}
  def shared_many(organization_id, mission_id, scids) do
    case Spacecraft.missions_flying_scids(organization_id, scids, mission_id) do
      flying when flying == %{} ->
        %{}

      flying ->
        mine = account_ids(organization_id, mission_id)
        common = common_accounts(organization_id, mine, flying)
        accounts = named_accounts(organization_id, common)

        for {scid, missions} <- flying,
            shared = sharing(missions, common, accounts),
            shared != [],
            into: %{},
            do: {scid, shared}
    end
  end

  # Per other mission, the provider accounts it shares with this one.
  defp common_accounts(organization_id, mine, flying) do
    flying
    |> Map.values()
    |> List.flatten()
    |> Enum.uniq()
    |> Map.new(&{&1, MapSet.intersection(mine, account_ids(organization_id, &1))})
  end

  defp named_accounts(organization_id, common) do
    common
    |> Map.values()
    |> Enum.reduce(MapSet.new(), &MapSet.union/2)
    |> Map.new(&{&1, account(organization_id, &1)})
  end

  defp sharing(missions, common, accounts) do
    for other <- missions, shared = Map.fetch!(common, other), MapSet.size(shared) > 0 do
      %{mission_id: other, provider_accounts: Enum.map(shared, &accounts[&1])}
    end
  end

  defp account_ids(organization_id, mission_id) do
    for provider <- ProviderSetup.list_providers(organization_id, mission_id),
        is_binary(provider.provider_account_id),
        into: MapSet.new(),
        do: provider.provider_account_id
  end

  defp account(organization_id, account_id) do
    case ProviderAccounts.fetch_for_system(organization_id, account_id) do
      {:ok, account, _version} -> %{id: account_id, name: account.display_name}
      {:error, _reason} -> %{id: account_id, name: nil}
    end
  end
end
