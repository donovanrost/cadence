defmodule Cadence.Reads.AttentionObject do
  @moduledoc """
  The wire `attention` object of one attention item (the queue row's `attention`, pass rows, the
  acknowledge/resolve responses) and of one resolution, names resolved (ux U31, U45, U66). A source
  hands its raw item to `Cadence.Reads.AttentionIssue`, which calls `object/2`; the queue's
  `resolved` entries come from `resolved/2`.

  Station and provider names come from `lookups/2`, memoized per load; spacecraft names from the
  registered attention directory (`Cadence.Platform.Attention.names/3`).
  """

  alias Cadence.Management.GroundStations
  alias Cadence.Management.GroundStations.Contracts.StationRefs
  alias Cadence.Management.Providers
  alias Cadence.Platform.Attention
  alias Cadence.Platform.Attention.Contracts.Resolution
  alias Cadence.Platform.ReadMemo
  alias Cadence.Reads.AttentionObject.SourceKeys
  alias Cadence.Reads.ContactStartAttention.StartFields
  alias Cadence.Reads.PassUplink
  alias Cadence.Reads.ScidMismatchAttention.MismatchFields

  @doc "Spacecraft ids an item names: its own and a `contact_start` holder's or the journal disk's holders."
  @spec spacecraft_ids(map()) :: [binary()]
  def spacecraft_ids(%{source: "contact_start"} = attention),
    do: StartFields.spacecraft_ids(attention)

  # U66: the journal disk's holders are named (fe-ops), though the row has no spacecraft itself.
  def spacecraft_ids(%{conflict: "journal_disk", journal_disk: %{holders: holders}}),
    do: Enum.map(holders, & &1.spacecraft_id)

  def spacecraft_ids(attention),
    do:
      Enum.reject(
        Map.get(attention, :spacecraft_ids) || [Map.get(attention, :spacecraft_id)],
        &is_nil/1
      )

  @doc "Name lookups for `object/2` of `items`: stations and providers (memoized), and their craft."
  @spec lookups(binary(), binary(), [map()]) :: map()
  def lookups(org, mission_id, items) do
    ids = items |> Enum.flat_map(&spacecraft_ids/1) |> Enum.uniq()
    org |> lookups(mission_id) |> Map.put(:spacecraft, Attention.names(org, mission_id, ids))
  end

  @doc "Station and provider name lookups for `object/2`."
  @spec lookups(binary(), binary()) :: map()
  def lookups(org, mission_id) do
    {:ok, names} =
      ReadMemo.fetch({:attention_lookups, org, mission_id}, fn ->
        stations = GroundStations.station_ref_index(org, mission_id)

        {:ok,
         %{
           spacecraft: %{},
           station: &StationRefs.resolve(&1, stations),
           providers:
             org
             |> Providers.list_providers(mission_id)
             |> Map.new(&{&1.provider_id, %{id: &1.provider_id, name: &1.display_name}})
         }}
      end)

    names
  end

  @doc "The queue id of an attention item: `attention:<source>:<id>`."
  @spec item_id(map()) :: binary()
  def item_id(%{source: source, id: id}), do: "attention:#{source}:#{id}"

  @doc """
  The wire `attention` object of one item from the attention read (the queue row's
  `attention`, pass rows, the acknowledge/resolve responses), names resolved with `lookups/2`.
  """
  @spec object(map(), map()) :: map()
  def object(attention, names) do
    %{
      id: attention.id,
      source: attention.source,
      conflict: Map.get(attention, :conflict),
      state: attention.state,
      acknowledged_by: Map.get(attention, :acknowledged_by),
      contact_id: Map.get(attention, :contact_id),
      reservation_id: Map.get(attention, :provider_reservation_id),
      station: station(Map.get(attention, :ground_station_ref), names),
      provider: provider(Map.get(attention, :provider_id), names),
      starts_at: Map.get(attention, :starts_at),
      raised_at: attention.raised_at,
      provider_message: Map.get(attention, :provider_message),
      resolution: Map.get(attention, :resolution),
      uplink: uplink(attention),
      release: release(attention)
    }
    |> Map.merge(source_fields(attention, names))
  end

  defp source_fields(%{source: "contact_start"} = attention, names),
    do: StartFields.fields(attention, names.spacecraft, names.station)

  # ux U81 §2 (#102): the pass's craft and its refused frames, summed over its paths.
  defp source_fields(%{source: "contact_scid_mismatch"} = attention, names),
    do: MismatchFields.fields(attention, names.spacecraft)

  # §11 L14: what the provider changed, for the decision block.
  defp source_fields(%{source: "provider_change"} = attention, _names) do
    attention
    |> Map.take([:provider_change, :deadline_at])
    |> Map.update(:provider_change, nil, &provider_change/1)
  end

  # U66: each holder of the journal disk with its spacecraft and station named (fe-ops: Now has no
  # fleet or station lookup of its own).
  defp source_fields(%{conflict: "journal_disk", journal_disk: disk} = attention, names) do
    holders =
      Enum.map(disk.holders, fn holder ->
        Map.merge(holder, %{
          spacecraft: holder_spacecraft(holder.spacecraft_id, names),
          station: station(holder.ground_station_ref, names)
        })
      end)

    attention |> SourceKeys.take() |> Map.put(:journal_disk, %{disk | holders: holders})
  end

  defp source_fields(attention, _names), do: SourceKeys.take(attention)

  defp holder_spacecraft(id, names) do
    case spacecraft(id, names) do
      [member] -> Map.take(member, [:id, :name, :scid])
      [] -> nil
    end
  end

  @doc """
  A provider change as the console reads it (ux U44): one `state`, which is `expired` for a
  pending change whose pass has ended (domain's derived `expired`, kept alongside).
  """
  @spec provider_change(map() | nil) :: map() | nil
  def provider_change(%{expired: true} = change), do: %{change | state: "expired"}
  def provider_change(change), do: change

  # D2 Release whose cancel the provider didn't confirm (domain 548b8dd9).
  defp release(%{source: "pass_release"} = attention),
    do: %{outcome: Map.get(attention, :outcome), reason: Map.get(attention, :provider_reason)}

  defp release(_attention), do: nil

  # U33 / DECISIONS #58: a blocked pass holding queued command groups back.
  defp uplink(%{source: "uplink_blocked"} = attention) do
    %{
      state: "blocked",
      reason: PassUplink.reason_key(attention.reason),
      since: attention.raised_at,
      command_group_ids: Map.get(attention, :command_group_ids, [])
    }
  end

  defp uplink(_attention), do: nil

  # A provider closure names the provider; a user names themself; a system closure has no actor
  # name (ux: "Resolved: cancel confirmed").
  @doc "The wire entry of one resolution row, ids as the rows it replaces."
  @spec resolved(Resolution.t(), map()) :: map()
  def resolved(%Resolution{} = resolution, names) do
    entry =
      Map.merge(resolution.fields, %{
        source: resolution.source,
        id: resolution.key,
        resolved_by: resolution.resolved_by,
        action: resolution.action,
        resolved_at: resolution.resolved_at,
        note: resolution.note
      })

    by = actor_map(entry.resolved_by)

    %{
      id: item_id(entry),
      resolved_by: %{
        kind: by["kind"],
        id: by["id"],
        name: resolved_name(by, names)
      },
      action: entry.action,
      resolved_at: entry.resolved_at,
      note: Map.get(entry, :note),
      # U50 (fe-ops, ux): a booked pass ends at LOS, a hand-started contact just ends.
      reservation_id: Map.get(entry, :provider_reservation_id),
      booked: is_binary(Map.get(entry, :provider_reservation_id)),
      # U66: when the journal's disk refused telemetry before it cleared; null otherwise.
      refused: refused(entry)
    }
    |> Map.merge(resolution_fields(entry))
  end

  # U61 (domain's plan_coverage): the words its resolution lines need.
  defp resolution_fields(%{source: "plan_coverage"} = entry),
    do: Map.take(entry, [:day, :from_state, :plan_revision, :booking])

  defp resolution_fields(_entry), do: %{}
  defp refused(%{refused_from: %DateTime{} = from, refused_to: to}), do: %{from: from, to: to}
  defp refused(_entry), do: nil

  # A source may name its resolver as a bare kind ("system", listener_refusal).
  defp actor_map(%{} = by), do: by
  defp actor_map(kind) when is_binary(kind), do: %{"kind" => kind}
  defp actor_map(_none), do: %{}

  defp resolved_name(%{"kind" => "provider", "id" => id} = by, names),
    do: provider(id, names).name || by["name"]

  defp resolved_name(by, _names), do: by["name"]

  defp spacecraft(nil, _names), do: []

  defp spacecraft(id, names) do
    case Map.fetch(names.spacecraft, id) do
      {:ok, member} -> [member]
      :error -> []
    end
  end

  defp station(ref, names), do: names.station.(ref)

  defp provider(nil, _names), do: %{id: nil, name: nil}

  defp provider(id, names),
    do: Map.get(names.providers, id, %{id: id, name: nil})
end
