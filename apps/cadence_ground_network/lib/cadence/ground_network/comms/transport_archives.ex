defmodule Cadence.GroundNetwork.Comms.TransportArchives do
  @moduledoc """
  The archived versions of a batched transport run, written where the rows are (QA-MS3b03).

  An archive changes three things about a transport: its version, its lifecycle state and the
  time in its metadata. Everything else is the previous version's, so the database copies that
  row (`INSERT ... SELECT`) and the run neither reads the five jsonb documents back out of it nor
  encodes them in again. The row written is the one `TransportRow.changeset/1` would write for the
  same `TransportStore.archived_version/2` struct.
  """

  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.Platform.Repo

  @sql """
  INSERT INTO ground_network.comms_transports AS archive
    (transport_id, organization_id, mission_id, version, lifecycle_state, display_name, origin,
     transport_kind, direction_capability, adapter_key, configuration, ground_station_id,
     mission_provider_id, mission_provider_version, service_profile_ref, delivery_profile_ref,
     provider_configuration_snapshot, materialized_provider_profile_id, metadata, inserted_at)
  SELECT previous.transport_id, previous.organization_id, previous.mission_id, previous.version + 1,
         'archived', previous.display_name, previous.origin, previous.transport_kind,
         previous.direction_capability, previous.adapter_key, previous.configuration,
         previous.ground_station_id, previous.mission_provider_id,
         previous.mission_provider_version, previous.service_profile_ref,
         previous.delivery_profile_ref, previous.provider_configuration_snapshot,
         previous.materialized_provider_profile_id,
         jsonb_set(
           previous.metadata,
           '{value}',
           COALESCE(previous.metadata -> 'value', '{}'::jsonb) ||
             jsonb_build_object('archived_at', batch.archived_at)
         ),
         (clock_timestamp() AT TIME ZONE 'UTC')
  FROM unnest($3::text[], $4::bigint[], $5::text[]) AS batch(transport_id, version, archived_at)
  JOIN ground_network.comms_transports AS previous
    ON previous.transport_id = batch.transport_id AND previous.version = batch.version
  WHERE previous.organization_id = $1 AND previous.mission_id = $2
  ON CONFLICT (mission_id, transport_id, version) DO NOTHING
  """

  @doc """
  Writes the archived versions `archives` (each the struct `TransportStore.archived_version/2`
  gave, so its version is the previous version plus one) in one statement. `:ok`, or
  `{:error, :transport_changed}` when a previous version is gone or its successor already exists.
  """
  @spec insert(binary(), binary(), [Transport.t()]) :: :ok | {:error, :transport_changed}
  def insert(_organization_id, _mission_id, []), do: :ok

  def insert(organization_id, mission_id, archives) do
    ids = Enum.map(archives, & &1.transport_id)
    previous = Enum.map(archives, &(&1.version - 1))
    at = Enum.map(archives, &DateTime.to_iso8601(Map.fetch!(&1.metadata, "archived_at")))

    %{num_rows: written} =
      Repo.query!(@sql, [organization_id, mission_id, ids, previous, at],
        source: "comms_transports"
      )

    if written == length(archives), do: :ok, else: {:error, :transport_changed}
  end
end
