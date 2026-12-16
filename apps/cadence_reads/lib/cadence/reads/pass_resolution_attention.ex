defmodule Cadence.Reads.PassResolutionAttention do
  @moduledoc """
  The `pass_resolution` source of the mission attention read (DECISIONS #54): conflicts left
  by resolving unconfirmed bookings, and the operator actions on them (acknowledge, resolve).
  The shape is the one every attention source gives `Cadence.Platform.Attention`. The actions
  change the conflict row, so control does them (`BookingResolutions.acknowledge_conflict/3`,
  `BookingResolutions.resolve_conflict/4`, called by the console); this module answers with the item.
  """

  @behaviour Cadence.Platform.Attention.Contracts.Source

  import Ecto.Query

  alias Cadence.Control.Contacts.BookingResolutions.Row
  alias Cadence.Platform.Attention.Contracts.Action
  alias Cadence.Platform.Attention.Contracts.Query
  alias Cadence.Platform.Repo
  alias Cadence.Reads.AttentionIssue

  @source "pass_resolution"
  @live ~w(open acknowledged)

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :acknowledge},
      %Action{name: :resolve, input: :reason}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def outcome(action, %Query{} = query, _before, %Row{} = row)
      when action in [:acknowledge, :resolve],
      do: {:ok, AttentionIssue.present(__MODULE__, item(row), query)}

  @impl true
  def pass_attached?, do: true

  @doc "Open and acknowledged conflicts, soonest pass first."
  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    Row
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> where([r], r.conflict_state in ^@live)
    |> order_by([r], asc: r.starts_at, asc: r.booking_resolution_id)
    |> Repo.all()
    |> Enum.map(&item/1)
  end

  @doc "Conflicts resolved since `since`, with who or what resolved them."
  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    Row
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> where([r], r.conflict_state == "resolved" and r.conflict_resolved_at >= ^since)
    |> order_by([r], desc: r.conflict_resolved_at)
    |> Repo.all()
    |> Enum.map(fn row ->
      %{
        id: row.booking_resolution_id,
        source: @source,
        resolved_by: row.conflict_resolved_by,
        action: row.conflict_resolution_action,
        resolved_at: row.conflict_resolved_at
      }
    end)
  end

  @doc "`%{open: n, acknowledged: n}` in one grouped query."
  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: non_neg_integer()}
  @impl true
  def counts(org, mission) do
    counts =
      Row
      |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
      |> where([r], r.conflict_state in ^@live)
      |> group_by([r], r.conflict_state)
      |> select([r], {r.conflict_state, count(r.booking_resolution_id)})
      |> Repo.all()
      |> Map.new()

    %{open: Map.get(counts, "open", 0), acknowledged: Map.get(counts, "acknowledged", 0)}
  end

  @doc "The console item of a booking conflict row (what the control action returned)."
  @spec item(Row.t()) :: map()
  def item(%Row{} = row) do
    %{
      id: row.booking_resolution_id,
      source: @source,
      conflict: row.conflict,
      state: row.conflict_state,
      acknowledged_by: row.conflict_acknowledged_by,
      spacecraft_id: row.spacecraft_id,
      contact_id: row.scheduled_contact_id,
      provider_reservation_id: row.provider_reservation_id,
      provider_contact_ref: row.provider_contact_ref,
      ground_station_ref: row.ground_station_ref,
      provider_id: row.provider_id,
      starts_at: row.starts_at,
      ends_at: row.ends_at,
      raised_at: row.conflict_raised_at,
      provider_message: row.conflict_document["provider_message"],
      resolution: %{
        action: row.action,
        actor: row.actor_document,
        at: row.inserted_at,
        note: row.note,
        provider_reference: row.provider_reference
      }
    }
  end
end
