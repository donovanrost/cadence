defmodule Cadence.Contacts.ReservationContactSummary do
  @moduledoc """
  What a mission's provider reservations say about contact now: which spacecraft are in contact,
  the next AOS and the last LOS of each (fleet status and the ops counts).
  """

  import Ecto.Query

  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Platform.Repo

  @upcoming_states ~w(confirmed active)
  @dead_states ~w(rejected canceling canceled failed)

  @doc """
  Per-spacecraft contact facts at `now` from booked reservations:
  `%{tracked?: bool, passes_next_2h: n, by_spacecraft: %{id => %{in_contact,
  next_aos_at, last_los_at}}}`. `tracked?` is `false` when the mission has no
  reservations at all, so callers can say "not tracked" instead of "no contact".
  """
  @spec contact_summary(binary(), binary(), DateTime.t()) :: map()
  def contact_summary(org, mission, %DateTime{} = now) do
    base =
      where(ProviderReservationRow, [r], r.organization_id == ^org and r.mission_id == ^mission)

    if Repo.exists?(base) do
      in_contact = in_contact_ids(base, now)

      next =
        base
        |> where([r], r.starts_at > ^now and r.lifecycle_state in @upcoming_states)
        |> group_by([r], r.spacecraft_id)
        |> select([r], {r.spacecraft_id, min(r.starts_at)})
        |> Repo.all()
        |> Map.new()

      last = last_los(org, mission, now)
      passes_next_2h = passes_next_2h(base, now)

      ids =
        in_contact
        |> MapSet.to_list()
        |> Enum.concat(Map.keys(next))
        |> Enum.concat(Map.keys(last))

      %{
        tracked?: true,
        passes_next_2h: passes_next_2h,
        by_spacecraft:
          ids
          |> Enum.uniq()
          |> Map.new(fn id ->
            {id,
             %{
               in_contact: MapSet.member?(in_contact, id),
               next_aos_at: Map.get(next, id),
               last_los_at: Map.get(last, id)
             }}
          end)
      }
    else
      %{tracked?: false, passes_next_2h: nil, by_spacecraft: %{}}
    end
  end

  @doc """
  What the whole mission needs of its reservations and nothing per spacecraft (R104, QA-7302):
  `%{tracked?: bool, passes_next_2h: n | nil, in_contact: [id]}`. The counts and the in-contact
  filter of a fleet page need who is in contact and how many passes are near; each is one
  aggregate statement over the reservations (the ids follow the spacecraft in contact now), and
  neither reads a next AOS or a last LOS. `for_spacecraft/4` gives those for a page's ids.
  """
  @spec mission_contact(binary(), binary(), DateTime.t()) :: map()
  def mission_contact(org, mission, %DateTime{} = now) do
    base =
      where(ProviderReservationRow, [r], r.organization_id == ^org and r.mission_id == ^mission)

    if Repo.exists?(base) do
      %{
        tracked?: true,
        passes_next_2h: passes_next_2h(base, now),
        in_contact: base |> in_contact_ids(now) |> MapSet.to_list()
      }
    else
      %{tracked?: false, passes_next_2h: nil, in_contact: []}
    end
  end

  @doc """
  Contact facts of the listed spacecraft only (a page's ids): `%{tracked?: bool, by_spacecraft:
  %{id => %{in_contact, next_aos_at, last_los_at}}}`, from the same predicates as
  `contact_summary/3`. Two statements keyed by the ids (the reservations of those spacecraft, and
  one index probe per id for the last LOS), so the cost follows the ids and not the mission. A
  spacecraft with no reservation is absent (not in contact, no next AOS, no last LOS).
  """
  @spec for_spacecraft(binary(), binary(), [binary()], DateTime.t()) :: map()
  def for_spacecraft(_org, _mission, [], %DateTime{}), do: %{tracked?: false, by_spacecraft: %{}}

  def for_spacecraft(org, mission, ids, %DateTime{} = now) when is_list(ids) do
    base =
      where(ProviderReservationRow, [r], r.organization_id == ^org and r.mission_id == ^mission)

    if Repo.exists?(base) do
      rows =
        base
        |> where([r], r.spacecraft_id in ^ids)
        |> group_by([r], r.spacecraft_id)
        |> select([r], {
          r.spacecraft_id,
          fragment(
            "bool_or(? <= ? AND ? > ? AND (? = 'active' OR ? = 'pass') AND ? <> ALL(?))",
            r.starts_at,
            ^now,
            r.ends_at,
            ^now,
            r.lifecycle_state,
            r.pass_phase,
            r.lifecycle_state,
            ^@dead_states
          ),
          type(
            fragment(
              "min(?) FILTER (WHERE ? > ? AND ? = ANY(?))",
              r.starts_at,
              r.starts_at,
              ^now,
              r.lifecycle_state,
              ^@upcoming_states
            ),
            :utc_datetime_usec
          )
        })
        |> Repo.all()

      last = last_los_for(org, mission, ids, now)

      by_spacecraft =
        rows
        |> Map.new(fn {id, in_contact, next} ->
          {id, %{in_contact: in_contact == true, next_aos_at: next}}
        end)
        |> merge_last(last)

      %{tracked?: true, by_spacecraft: by_spacecraft}
    else
      %{tracked?: false, by_spacecraft: %{}}
    end
  end

  # Each active spacecraft's newest booked reservation that has ended: one index probe per
  # spacecraft (`ORDER BY ends_at DESC LIMIT 1`), so the cost follows the fleet and not the
  # booking history. The identity comes from the fleet directory view. The booked states are
  # literals the partial index `provider_reservations_last_los_idx` repeats (the planner uses a
  # partial index only for the same predicate).
  @last_los_sql """
  SELECT craft.spacecraft_id, last.ends_at
  FROM fleet.fleet_spacecraft_directory craft
  CROSS JOIN LATERAL (
    SELECT r.ends_at
    FROM contacts.provider_reservations r
    WHERE r.organization_id = craft.organization_id
      AND r.mission_id = craft.mission_id
      AND r.spacecraft_id = craft.spacecraft_id
      AND r.ends_at <= $3
      AND r.lifecycle_state IN ('confirmed', 'active', 'completed')
    ORDER BY r.ends_at DESC
    LIMIT 1
  ) last
  WHERE craft.organization_id = $1
    AND craft.mission_id = $2
    AND craft.lifecycle_state = 'active'
  """

  defp last_los(org, mission, now) do
    %{rows: rows} = Repo.query!(@last_los_sql, [org, mission, now])

    Map.new(rows, fn [spacecraft_id, ends_at] ->
      {spacecraft_id, DateTime.from_naive!(ends_at, "Etc/UTC")}
    end)
  end

  defp merge_last(by_spacecraft, last) do
    Enum.reduce(last, by_spacecraft, fn {id, los}, acc ->
      Map.update(
        acc,
        id,
        %{in_contact: false, next_aos_at: nil, last_los_at: los},
        &Map.put(&1, :last_los_at, los)
      )
    end)
    |> Map.new(fn {id, facts} -> {id, Map.put_new(facts, :last_los_at, nil)} end)
  end

  defp in_contact_ids(base, now) do
    base
    |> where([r], r.starts_at <= ^now and r.ends_at > ^now)
    |> where([r], r.lifecycle_state == "active" or r.pass_phase == "pass")
    |> where([r], r.lifecycle_state not in @dead_states)
    |> distinct(true)
    |> select([r], r.spacecraft_id)
    |> Repo.all()
    |> MapSet.new()
  end

  defp passes_next_2h(base, now) do
    soon = DateTime.add(now, 2 * 3_600)

    base
    |> where([r], r.starts_at > ^now and r.starts_at <= ^soon)
    |> where([r], r.lifecycle_state in @upcoming_states)
    |> Repo.aggregate(:count)
  end

  # The same probe for the listed ids: `unnest` of the page's ids drives the lateral.
  @last_los_for_sql """
  SELECT ids.spacecraft_id, last.ends_at
  FROM unnest($3::text[]) AS ids(spacecraft_id)
  CROSS JOIN LATERAL (
    SELECT r.ends_at
    FROM contacts.provider_reservations r
    WHERE r.organization_id = $1
      AND r.mission_id = $2
      AND r.spacecraft_id = ids.spacecraft_id
      AND r.ends_at <= $4
      AND r.lifecycle_state IN ('confirmed', 'active', 'completed')
    ORDER BY r.ends_at DESC
    LIMIT 1
  ) last
  """

  defp last_los_for(org, mission, ids, now) do
    %{rows: rows} = Repo.query!(@last_los_for_sql, [org, mission, ids, now])

    Map.new(rows, fn [spacecraft_id, ends_at] ->
      {spacecraft_id, DateTime.from_naive!(ends_at, "Etc/UTC")}
    end)
  end
end
