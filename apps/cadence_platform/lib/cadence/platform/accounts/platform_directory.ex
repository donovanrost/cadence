defmodule Cadence.Platform.Accounts.PlatformDirectory do
  @moduledoc """
  People's display names for the platform admin area, over the identity context's own rows.
  Callers go through `Cadence.Platform.Administration.PlatformNames`, which admits a platform
  administrator in admin mode first.
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts.UserRow
  alias Cadence.Platform.Repo

  @doc """
  `%{user_id => display_name | nil}` for any of `user_ids`, in any organization: display name
  only, never the email (#470). Platform-admin reads only, through
  `Administration.PlatformNames`, which checks `Administration.Access` first.
  """
  @spec display_names([binary()]) :: %{binary() => binary() | nil}
  def display_names([]), do: %{}

  def display_names(user_ids) when is_list(user_ids) do
    UserRow
    |> where([u], u.user_id in ^Enum.uniq(user_ids))
    |> select([u], {u.user_id, u.display_name})
    |> Repo.all()
    |> Map.new(fn {id, name} -> {id, if(is_binary(name) and name != "", do: name)} end)
  end
end
