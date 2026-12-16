defmodule Cadence.MissionRuntime.Protocol do
  @moduledoc """
  The data plane's boundary for protocol records: the archive of packets and transfer frames, and
  the quarantine of records the archive could not store.

  The record types (`PacketRecord`, `TransferFrameRecord`, `ProtocolAnomaly`, `Origin`) are
  `Cadence.MissionRuntime.Protocol.Contracts.*`. Reads and control use the archive lookups below; an
  operator's retry or discard of a quarantined item is a write the quarantine owns.
  """

  alias Cadence.MissionRuntime.Protocol.RecordArchive
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Quarantine

  @doc "The origin of each archived packet named in `packet_ids`, in one lookup."
  @spec fetch_packet_origins(binary(), [binary()]) ::
          {:ok, %{binary() => map() | nil}} | {:error, term()}
  def fetch_packet_origins(mission_id, packet_ids),
    do: RecordArchive.fetch_packet_origins(mission_id, packet_ids)

  @doc "As `fetch_packet_origins/2`, under an explicit archive policy."
  @spec fetch_packet_origins(map(), binary(), [binary()]) ::
          {:ok, %{binary() => map() | nil}} | {:error, term()}
  def fetch_packet_origins(policy, mission_id, packet_ids),
    do: RecordArchive.fetch_packet_origins(policy, mission_id, packet_ids)

  @doc "Transfer frames Cadence recorded per realized contact, or `:unknown`."
  @spec received_frames(binary(), [binary()]) ::
          {:ok, %{binary() => non_neg_integer()}} | :unknown
  def received_frames(mission_id, realized_contact_ids),
    do: RecordArchive.received_frames(mission_id, realized_contact_ids)

  @doc "The mission's quarantined entries, oldest first."
  @spec quarantine_rows(binary()) :: [struct()]
  def quarantine_rows(mission_id), do: Quarantine.rows(mission_id)

  @doc "One quarantined item's entries: a contact (or none) and an error code."
  @spec quarantine_item_rows(binary(), binary() | nil, binary()) :: [struct()]
  def quarantine_item_rows(mission_id, realized_contact_id, error_code),
    do: Quarantine.item_rows(mission_id, realized_contact_id, error_code)

  @doc "When a quarantined item's last entry expires."
  @spec quarantine_expires_at([struct()]) :: DateTime.t()
  def quarantine_expires_at(rows), do: Quarantine.expires_at(rows)

  @doc "Counts of an item's entries by record kind."
  @spec quarantine_counts([struct()]) :: map()
  def quarantine_counts(rows), do: Quarantine.counts(rows)

  @doc "The id of a quarantined item."
  @spec quarantine_item_id(binary() | nil, binary()) :: binary()
  def quarantine_item_id(realized_contact_id, error_code),
    do: Quarantine.item_id(realized_contact_id, error_code)

  @doc "The contact and error code an item id names."
  @spec parse_quarantine_item_id(binary()) :: {:ok, {binary() | nil, binary()}} | :error
  def parse_quarantine_item_id(id), do: Quarantine.parse_item_id(id)

  @doc "The items operators resolved since `since`."
  @spec quarantine_resolutions_since(binary(), DateTime.t()) :: [struct()]
  def quarantine_resolutions_since(mission_id, %DateTime{} = since),
    do: Quarantine.resolutions_since(mission_id, since)

  @doc "Retries a quarantined item through the archive."
  @spec retry_quarantine_item(binary(), binary() | nil, binary(), map(), keyword()) ::
          {:ok, %{indexed: non_neg_integer(), still_failing: non_neg_integer()}}
          | {:error, term()}
  def retry_quarantine_item(mission_id, realized_contact_id, error_code, actor, opts \\ []),
    do: Quarantine.retry_item(mission_id, realized_contact_id, error_code, actor, opts)

  @doc "Discards a quarantined item with the operator's note."
  @spec discard_quarantine_item(binary(), binary() | nil, binary(), map(), binary()) ::
          {:ok, %{discarded: pos_integer()}} | {:error, term()}
  def discard_quarantine_item(mission_id, realized_contact_id, error_code, actor, note),
    do: Quarantine.discard_item(mission_id, realized_contact_id, error_code, actor, note)
end
