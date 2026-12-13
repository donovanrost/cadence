defmodule Cadence.Platform.Accounts.ActorNames do
  @moduledoc """
  The queries behind `Cadence.Platform.Accounts.Contracts.ActorRef`: who among a set of actor ids
  and documents is a person or a service, and the names this organization may see. The value and
  its pure reading (`ActorRef.ref/2`, `ActorRef.document/2`) are the Contracts'; the rules for
  what a name shows are in `ActorRef`'s moduledoc.
  """

  alias Cadence.Platform.Accounts.Contracts.ActorRef
  alias Cadence.Platform.Accounts.MemberNames
  alias Cadence.Platform.Auth

  @doc "One actor id. For many, use `names/2` and `ActorRef.ref/2`."
  @spec resolve(binary() | nil, binary()) :: ActorRef.t()
  def resolve(organization_id, id) when is_binary(id),
    do: ActorRef.ref(id, names(organization_id, [id]))

  @doc """
  What `ActorRef.ref/2` and `ActorRef.document/2` need for `refs` (actor ids, stored actor
  documents, or both): who among them is a person or a service at all, and the names this
  organization may see.
  """
  @spec names(binary() | nil, [binary() | map() | nil]) :: ActorRef.names()
  def names(organization_id, refs) when is_list(refs) do
    ids = refs |> Enum.flat_map(&ActorRef.ids/1) |> Enum.uniq()
    user_ids = MemberNames.people(ids)
    {service_ids, services} = existing_services(organization_id, ids)

    %{
      users: member_names(organization_id, MapSet.to_list(user_ids)),
      user_ids: user_ids,
      services: services,
      service_ids: service_ids
    }
  end

  # Every service among the ids (any organization, so a foreign one still reads as a service),
  # and the names of this organization's own.
  defp existing_services(organization_id, ids) do
    own =
      if is_binary(organization_id),
        do: Auth.organization_service_identities(organization_id, ids),
        else: %{}

    {Auth.service_identity_ids(ids), own}
  end

  defp member_names(organization_id, user_ids) when is_binary(organization_id),
    do: MemberNames.members(organization_id, user_ids)

  defp member_names(_no_organization, _user_ids), do: %{}
end
