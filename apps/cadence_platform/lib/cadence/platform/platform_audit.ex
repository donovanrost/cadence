defmodule Cadence.Platform.PlatformAudit do
  @moduledoc """
  The platform audit (console L7): what platform administrators did, with the actor from the
  scope, the organization it touched (if any) and a target. Entries hold ids, names and
  timestamps, never a token, password or digest.

  Actions: `organization_created`, `invitation_created`, `invitation_withdrawn`,
  `service_identity_issued`, `service_identity_rotated`, `service_identity_revoked`,
  `admin_mode_entered` (`details.expires_at`), `admin_mode_left`, `platform_binding_switched`
  (DECISIONS #90: `details` reason, affected_missions, live_passes_total, from and to).
  """

  import Ecto.Query

  require Logger

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Audited
  alias Cadence.Platform.PlatformAudit.PlatformEventRow
  alias Cadence.Platform.Repo

  @actions ~w(organization_created invitation_created invitation_withdrawn service_identity_issued
              service_identity_rotated service_identity_revoked admin_mode_entered admin_mode_left
              platform_binding_switched)

  @doc "The actions the platform audit records."
  def actions, do: @actions

  @doc """
  Records one action. `attrs`: `organization_id`, `target` (`{kind, id, label}`), `details`.

  Returns `{:error, :audit_unavailable}` when the entry can't be written, and never hides that
  as `:ok`: an effect whose audit entry can't be written is refused (authz AUD-5, #1297). Inside
  a transaction the caller rolls back; `audited/4` does that for an effect and its entry.
  """
  @spec record_event(binary(), binary(), map()) :: :ok | {:error, :audit_unavailable}
  def record_event(actor_id, action, attrs \\ %{})
      when action in @actions and is_binary(actor_id) do
    {kind, id, label} = Map.get(attrs, :target, {nil, nil, nil})

    row = %PlatformEventRow{
      platform_event_id: Ids.new("plev"),
      actor_id: actor_id,
      action: action,
      organization_id: Map.get(attrs, :organization_id),
      target_kind: kind,
      target_id: id,
      target_label: label,
      details: Map.get(attrs, :details, %{}),
      occurred_at: DateTime.utc_now()
    }

    # In its own savepoint, so a failed write leaves the caller's transaction usable.
    Repo.transaction(fn ->
      case Repo.insert(row) do
        {:ok, _row} -> :ok
        {:error, changeset} -> Repo.rollback(inspect(changeset.errors))
      end
    end)
    |> case do
      {:ok, :ok} ->
        _ = announce(Map.get(attrs, :organization_id))
        :ok

      {:error, why} ->
        unavailable(action, why)
    end
  rescue
    # Any failure to write the entry refuses the effect; none is hidden as `:ok`.
    error -> unavailable(action, Exception.message(error))
  end

  @doc """
  Runs `effect` and writes its audit entry in one transaction, so neither lands without the
  other. `effect` returns `{:ok, result}` (or `:ok`); `attrs` builds the entry from the result.
  Anything else the effect returns is passed back unchanged, with nothing recorded. When the
  entry can't be written, the effect is rolled back and the answer is
  `{:error, :audit_unavailable}`.
  """
  @spec audited(binary(), binary(), (-> {:ok, term()} | :ok | term()), (term() -> map())) ::
          {:ok, term()} | :ok | {:error, :audit_unavailable} | term()
  def audited(actor_id, action, effect, attrs)
      when action in @actions and is_function(effect, 0) and is_function(attrs, 1) do
    Repo.transaction(fn ->
      case effect.() do
        {:ok, result} -> record_or_rollback(actor_id, action, attrs.(result), {:ok, result})
        :ok -> record_or_rollback(actor_id, action, attrs.(:ok), :ok)
        other -> Repo.rollback({:effect, other})
      end
    end)
    |> case do
      {:ok, answer} -> answer
      {:error, {:effect, other}} -> other
      {:error, :audit_unavailable} -> {:error, :audit_unavailable}
    end
  end

  defp record_or_rollback(actor_id, action, attrs, answer) do
    case record_event(actor_id, action, attrs) do
      :ok -> answer
      {:error, :audit_unavailable} -> Repo.rollback(:audit_unavailable)
    end
  end

  defp unavailable(action, why) do
    Logger.error("platform audit write failed (#{action}): #{why}")
    {:error, :audit_unavailable}
  end

  # The organization audit shows the events that name an organization.
  defp announce(organization_id) when is_binary(organization_id),
    do: Audited.publish(organization_id, "platform")

  defp announce(_none), do: :ok

  @doc "Newest first; `after` is the last id of the previous page, `since` keeps the events at or after it."
  @spec list_events(keyword()) :: [PlatformEventRow.t()]
  def list_events(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    PlatformEventRow
    |> maybe_organization(Keyword.get(opts, :organization_id))
    |> maybe_after(Keyword.get(opts, :after))
    |> maybe_since(Keyword.get(opts, :since))
    |> order_by([e], desc: e.occurred_at, desc: e.platform_event_id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Who created each of these organizations, when recorded: `%{organization_id => actor_id}`."
  @spec event_creators([binary()]) :: %{binary() => binary()}
  def event_creators([]), do: %{}

  def event_creators(organization_ids) do
    PlatformEventRow
    |> where([e], e.action == "organization_created" and e.organization_id in ^organization_ids)
    |> select([e], {e.organization_id, e.actor_id})
    |> Repo.all()
    |> Map.new()
  end

  defp maybe_organization(query, nil), do: query
  defp maybe_organization(query, id), do: where(query, [e], e.organization_id == ^id)

  defp maybe_since(query, nil), do: query
  defp maybe_since(query, since), do: where(query, [e], e.occurred_at >= ^since)

  defp maybe_after(query, nil), do: query

  defp maybe_after(query, after_id) do
    case Repo.get(PlatformEventRow, after_id) do
      nil ->
        query

      last ->
        where(
          query,
          [e],
          e.occurred_at < ^last.occurred_at or
            (e.occurred_at == ^last.occurred_at and e.platform_event_id < ^last.platform_event_id)
        )
    end
  end
end
