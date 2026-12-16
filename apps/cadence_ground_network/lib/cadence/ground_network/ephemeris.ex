defmodule Cadence.GroundNetwork.Ephemeris do
  @moduledoc """
  What Cadence last did to give each mission provider each spacecraft's current orbit (#968),
  one row per (mission, provider, spacecraft):

  - `uploaded`: the provider accepted the current element set (`element_set_id`);
  - `failed`: the upload failed (`reason`, `attempts`); it is retried from `next_retry_at`;
  - `not_ready`: routing rules bind the pair but no route to the provider is ready (`reason`, the
    scheduling refusal); nothing was sent, and it is re-checked from `next_retry_at` (#974);
  - `lookup`: the provider looks orbits up by NORAD id, and the current set carries one;
  - `norad_id_missing`: the provider looks orbits up by NORAD id, and the current set has none.

  Written by `Cadence.GroundNetwork.Providers.EphemerisUploads`, in bulk; read as counts per provider.
  """

  import Ecto.Query

  alias Cadence.GroundNetwork.Ephemeris.StateRow, as: Row
  alias Cadence.Platform.Repo

  @statuses ~w(uploaded failed not_ready lookup norad_id_missing)
  @chunk 1_000

  @type state :: %{
          required(:provider_id) => binary(),
          required(:spacecraft_id) => binary(),
          required(:status) => binary(),
          optional(atom()) => term()
        }

  @spec statuses() :: [binary()]
  def statuses, do: @statuses

  @doc "The stored rows for these pairs, keyed by `{provider_id, spacecraft_id}` (one query)."
  @spec fetch_many(binary(), binary(), [{binary(), binary()}]) :: %{
          optional({binary(), binary()}) => map()
        }
  def fetch_many(_organization_id, _mission_id, []), do: %{}

  def fetch_many(organization_id, mission_id, pairs) do
    spacecraft_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    from(row in Row,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^spacecraft_ids
    )
    |> Repo.all()
    |> Map.new(&{{&1.provider_id, &1.spacecraft_id}, Map.from_struct(&1)})
    |> Map.take(pairs)
  end

  @doc "Replaces these pairs' rows (one statement per #{@chunk})."
  @spec put_all(binary(), binary(), [state()], DateTime.t()) :: :ok
  def put_all(_organization_id, _mission_id, [], _now), do: :ok

  def put_all(organization_id, mission_id, states, now) do
    rows =
      Enum.map(states, fn state ->
        %{
          organization_id: organization_id,
          mission_id: mission_id,
          provider_id: state.provider_id,
          spacecraft_id: state.spacecraft_id,
          status: state.status,
          element_set_id: Map.get(state, :element_set_id),
          content_sha256: Map.get(state, :content_sha256),
          provider_spacecraft_ref: Map.get(state, :provider_spacecraft_ref),
          provider_version: Map.get(state, :provider_version),
          bound_provider_version: Map.get(state, :bound_provider_version),
          attempts: Map.get(state, :attempts, 0),
          reason: Map.get(state, :reason),
          next_retry_at: Map.get(state, :next_retry_at),
          outcome_since: Map.get(state, :outcome_since, now),
          updated_at: now
        }
      end)

    rows
    |> Enum.chunk_every(@chunk)
    |> Enum.each(fn chunk ->
      Repo.insert_all(Row, chunk,
        on_conflict:
          {:replace_all_except, [:organization_id, :mission_id, :provider_id, :spacecraft_id]},
        conflict_target: [:mission_id, :provider_id, :spacecraft_id]
      )
    end)
  end

  @doc """
  Deletes the run's spacecraft's states whose (provider, spacecraft) pair is no longer bound
  (#983): a disabled rule, a removed transport, or a write that raced an archive. Such a row is
  never overwritten by a run, so without this `claim_due/2` would re-lease it forever. `bound`
  is the run's `bound_pairs/3` map; `only` restricts it to a retry run's pairs (nil: all of
  `spacecraft_ids`). Answers how many rows went.
  """
  @spec delete_unbound(binary(), binary(), [binary()], map(), [{binary(), binary()}] | nil) ::
          non_neg_integer()
  def delete_unbound(_organization_id, _mission_id, [], _bound, _only), do: 0

  def delete_unbound(organization_id, mission_id, spacecraft_ids, bound, only) do
    wanted =
      only &&
        MapSet.new(only, fn {spacecraft_id, provider_id} -> {provider_id, spacecraft_id} end)

    stale =
      from(row in Row,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.spacecraft_id in ^spacecraft_ids,
        select: {row.provider_id, row.spacecraft_id}
      )
      |> Repo.all()
      |> Enum.reject(&Map.has_key?(bound, &1))
      |> Enum.filter(&(wanted == nil or MapSet.member?(wanted, &1)))

    case stale do
      [] ->
        0

      keys ->
        {providers, spacecraft} = Enum.unzip(keys)

        {count, _rows} =
          from(row in Row,
            where:
              row.organization_id == ^organization_id and row.mission_id == ^mission_id and
                fragment(
                  "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
                  row.provider_id,
                  row.spacecraft_id,
                  ^providers,
                  ^spacecraft
                )
          )
          |> Repo.delete_all()

        count
    end
  end

  @doc """
  Deletes a provider's ephemeris states (#983): called in the archive transaction, so an
  archived provider leaves no due retry for `claim_due/2` to stage and no finding behind.
  """
  @spec delete_for_provider(binary(), binary(), binary()) :: non_neg_integer()
  def delete_for_provider(organization_id, mission_id, provider_id) do
    {count, _rows} =
      from(row in Row,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.provider_id == ^provider_id
      )
      |> Repo.delete_all()

    count
  end

  @doc """
  Claims the pairs due at `now` for another try: a failed upload, a `not_ready` pair to re-check,
  or one uploaded through a lower pinned version than its routing rules bind (to move to the
  higher once its route is ready). Moves their `next_retry_at` to `lease_until` and answers them
  as `{organization_id, mission_id, spacecraft_id, provider_id}` (one statement; the run that
  tries them overwrites the rows).
  """
  @spec claim_due(DateTime.t(), DateTime.t()) :: [{binary(), binary(), binary(), binary()}]
  def claim_due(now, lease_until) do
    {_count, claimed} =
      from(row in Row,
        where: not is_nil(row.next_retry_at) and row.next_retry_at <= ^now,
        select: {row.organization_id, row.mission_id, row.spacecraft_id, row.provider_id}
      )
      |> Repo.update_all(set: [next_retry_at: lease_until])

    Enum.uniq(claimed)
  end

  @doc """
  Per provider, its bound spacecraft that have a current element set, by bucket (one grouped
  query): `%{provider_id => %{status => n}}`. See `Cadence.GroundNetwork.EphemerisViews.Pairs.buckets/2`.
  """
  @spec buckets(binary(), binary()) :: %{optional(binary()) => %{optional(binary()) => integer()}}
  def buckets(organization_id, mission_id), do: pairs().buckets(organization_id, mission_id)

  @doc "Pending upload pairs across every mission, at most `limit` (one query)."
  @spec pending(pos_integer()) :: [{binary(), binary(), binary(), binary()}]
  def pending(limit), do: pairs().pending(limit)

  @doc "The bound pairs of these spacecraft that have a current element set (one query)."
  @spec bound_pairs(binary(), binary(), [binary()]) :: %{optional({binary(), binary()}) => map()}
  def bound_pairs(organization_id, mission_id, spacecraft_ids),
    do: pairs().bound_pairs(organization_id, mission_id, spacecraft_ids)

  defp pairs, do: Application.fetch_env!(:cadence_ground_network, :ephemeris_pairs)
end
