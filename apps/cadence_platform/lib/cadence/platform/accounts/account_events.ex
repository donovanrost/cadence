defmodule Cadence.Platform.Accounts.AccountEvents do
  @moduledoc """
  Changes a person made to their own sign-in, for the organization audit: `password_changed`
  (`details.other_sessions_signed_out`), `session_signed_out` (`details.session_id`,
  `details.current`) and `other_sessions_signed_out` (`details.count`). The actor is the
  signed-in user (always the account's owner today). Entries hold ids and counts, never a
  password, token or digest.
  """

  import Ecto.Query

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Accounts.AccountEventRow
  alias Cadence.Platform.Accounts.OrganizationMembershipRow
  alias Cadence.Platform.Audited
  alias Cadence.Platform.Repo

  @actions ~w(password_changed session_signed_out other_sessions_signed_out)

  @spec record(binary(), binary(), String.t(), map()) :: :ok
  def record(user_id, actor_id, action, details) when action in @actions do
    Repo.insert!(%AccountEventRow{
      account_event_id: Ids.new("acev"),
      user_id: user_id,
      actor_id: actor_id,
      action: action,
      details: details,
      occurred_at: DateTime.utc_now()
    })

    # The audit shows the event in every organization the user belongs to (or belonged to).
    user_id |> organization_ids() |> Enum.each(&Audited.publish(&1, "account"))
  end

  defp organization_ids(user_id) do
    OrganizationMembershipRow
    |> where([m], m.user_id == ^user_id)
    |> select([m], m.organization_id)
    |> distinct(true)
    |> Repo.all()
  end

  @doc "These users' events at or after `since` (all for nil), newest first, at most `limit`."
  @spec list([binary()], pos_integer(), DateTime.t() | nil) :: [map()]
  def list(user_ids, limit, since \\ nil)
  def list([], _limit, _since), do: []

  def list(user_ids, limit, since) do
    AccountEventRow
    |> where([e], e.user_id in ^user_ids)
    |> since(since)
    |> order_by([e], desc: e.occurred_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(
      &%{
        id: &1.account_event_id,
        user_id: &1.user_id,
        actor_id: &1.actor_id,
        action: &1.action,
        details: &1.details,
        at: &1.occurred_at
      }
    )
  end

  defp since(query, nil), do: query
  defp since(query, since), do: where(query, [e], e.occurred_at >= ^since)
end
