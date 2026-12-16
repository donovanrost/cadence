defmodule Cadence.Workspace.Administration do
  @moduledoc """
  People's names for the platform admin area (console L7: Admin › Organizations, Service
  identities, Audit), across organizations (#470). Its readers are platform administrators in
  admin mode, and that is enforced here: every call passes `PlatformAdmins.authorize/1` first, so
  it can't name anyone for a caller who isn't one (api-ops). Display name only, never the email;
  `nil` without one.

  A customer organization's reads name people by #146's rule C1 instead (`Accounts.ActorRef`).
  Only the platform admin reads (`Cadence.Workspace.Administration.*`) call this
  (`AdministrationTest`).
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts.UserRow
  alias Cadence.Platform.PlatformAdmins
  alias Cadence.Platform.Repo

  @doc "People's display names across organizations, for a platform administrator in admin mode."
  @spec platform_display_names(term(), [binary()]) ::
          {:ok, %{binary() => binary() | nil}} | {:error, term()}
  def platform_display_names(scope, user_ids) when is_list(user_ids) do
    with {:ok, _admin} <- PlatformAdmins.authorize(scope),
         do: {:ok, display_names(user_ids)}
  end

  defp display_names([]), do: %{}

  defp display_names(user_ids) do
    UserRow
    |> where([u], u.user_id in ^Enum.uniq(user_ids))
    |> select([u], {u.user_id, u.display_name})
    |> Repo.all()
    |> Map.new(fn {id, name} -> {id, if(is_binary(name) and name != "", do: name)} end)
  end
end
