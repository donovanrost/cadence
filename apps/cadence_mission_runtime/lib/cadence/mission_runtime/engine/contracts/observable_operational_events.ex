defmodule Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents do
  @moduledoc """
  Operational events of operational observables (the operational event vocabulary of this feature):
  `operational_observable_state_changed` and `operational_observable_metric_sampled`, built from the
  snapshot or sample attributes a transport's connection, a link's RF lock or its frame sync report.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    [
      %{kind: :operational_observable_state_changed, retention: :observable},
      %{kind: :operational_observable_metric_sampled, retention: :observable}
    ]
  end

  @impl true
  def retention_classes, do: [%{name: :observable, floor_window?: true}]

  @impl true
  def subject_kinds,
    do: [
      :ground_station,
      :link,
      :transport,
      :capability_instance,
      :spacecraft,
      :contact,
      :source_endpoint
    ]

  @impl true
  def source_record_kinds do
    [
      :operational_observable_snapshot,
      :connection_state_snapshot,
      :link_rf_lock_state_snapshot,
      :link_frame_sync_state_snapshot
    ]
  end

  def from_operational_observable_state_snapshot(attrs) when is_map(attrs) do
    snapshot_id =
      attrs
      |> Map.get(:snapshot_id, Map.get(attrs, "snapshot_id", Map.get(attrs, :source_record_id)))
      |> text_value!()

    observed_at = operational_observable_observed_at(attrs)

    replay_run_id = text_value(Map.get(attrs, :replay_run_id, Map.get(attrs, "replay_run_id")))
    payload = operational_observable_state_payload(attrs, observed_at)
    scope_kind = Map.fetch!(payload, :scope_kind)
    resource_id = Map.fetch!(payload, :resource_id)
    source_record_kind = operational_observable_state_source_record_kind(payload.observable_id)

    Event.new(%{
      event_id: scoped_event_id(source_record_kind, snapshot_id, replay_run_id),
      organization_id: Map.get(attrs, :organization_id, Map.get(attrs, "organization_id")),
      mission_id: fetch_required(attrs, :mission_id),
      occurred_at: observed_at,
      recorded_at: Map.get(attrs, :recorded_at, Map.get(attrs, "recorded_at", observed_at)),
      effective_at: observed_at,
      category: Map.get(attrs, :category, Map.get(attrs, "category", :comms)),
      kind: Map.get(attrs, :kind, Map.get(attrs, "kind", :operational_observable_state_changed)),
      severity: Map.get(attrs, :severity, Map.get(attrs, "severity", :info)),
      actor: Map.get(attrs, :actor, Map.get(attrs, "actor", %{kind: :system})),
      subject: %{kind: operational_observable_subject_kind(scope_kind), id: resource_id},
      scope: operational_observable_scope(payload, replay_run_id),
      causality:
        %{
          correlation_id: "#{payload.observable_id}:#{resource_id}",
          source_record_kind: source_record_kind,
          source_record_id: snapshot_id,
          replay_run_id: replay_run_id
        }
        |> compact(),
      payload: payload,
      current: payload,
      metadata: Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{}))
    })
  end

  def from_operational_observable_metric_sample(attrs) when is_map(attrs) do
    sample_id =
      attrs
      |> Map.get(:sample_id, Map.get(attrs, "sample_id", Map.get(attrs, :source_record_id)))
      |> text_value!()

    observed_at = operational_observable_observed_at(attrs)

    replay_run_id = text_value(Map.get(attrs, :replay_run_id, Map.get(attrs, "replay_run_id")))
    payload = operational_observable_metric_payload(attrs, observed_at)
    scope_kind = Map.fetch!(payload, :scope_kind)
    resource_id = Map.fetch!(payload, :resource_id)

    Event.new(%{
      event_id: scoped_event_id(:operational_observable_snapshot, sample_id, replay_run_id),
      organization_id: Map.get(attrs, :organization_id, Map.get(attrs, "organization_id")),
      mission_id: fetch_required(attrs, :mission_id),
      occurred_at: observed_at,
      recorded_at: Map.get(attrs, :recorded_at, Map.get(attrs, "recorded_at", observed_at)),
      effective_at: observed_at,
      category: Map.get(attrs, :category, Map.get(attrs, "category", :comms)),
      kind: Map.get(attrs, :kind, Map.get(attrs, "kind", :operational_observable_metric_sampled)),
      severity: Map.get(attrs, :severity, Map.get(attrs, "severity", :info)),
      actor: Map.get(attrs, :actor, Map.get(attrs, "actor", %{kind: :system})),
      subject: %{kind: operational_observable_subject_kind(scope_kind), id: resource_id},
      scope: operational_observable_scope(payload, replay_run_id),
      causality:
        %{
          correlation_id: "#{payload.observable_id}:#{resource_id}",
          source_record_kind: :operational_observable_snapshot,
          source_record_id: sample_id,
          replay_run_id: replay_run_id
        }
        |> compact(),
      payload: payload,
      current: payload,
      metadata: Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{}))
    })
  end

  defp operational_observable_observed_at(attrs) do
    Map.get(attrs, :observed_at) ||
      Map.get(attrs, "observed_at") ||
      Map.get(attrs, :occurred_at) ||
      Map.fetch!(attrs, "occurred_at")
  end

  defp operational_observable_state_payload(attrs, observed_at) do
    observable_id =
      attrs
      |> Map.get(:observable_id, Map.get(attrs, "observable_id"))
      |> text_value!()

    resource_id =
      attrs
      |> Map.get(:resource_id, Map.get(attrs, "resource_id"))
      |> text_value!()

    scope_kind =
      attrs
      |> Map.get(:scope_kind, Map.get(attrs, "scope_kind", :transport))
      |> normalize_kind()

    %{
      observable_id: observable_id,
      resource_id: resource_id,
      scope_kind: scope_kind,
      transport_id: text_value(Map.get(attrs, :transport_id, Map.get(attrs, "transport_id"))),
      spacecraft_id: text_value(Map.get(attrs, :spacecraft_id, Map.get(attrs, "spacecraft_id"))),
      contact_id:
        text_value(
          Map.get(
            attrs,
            :contact_id,
            Map.get(
              attrs,
              "contact_id",
              Map.get(attrs, :scheduled_contact_id, Map.get(attrs, :realized_contact_id))
            )
          )
        ),
      scheduled_contact_id:
        text_value(Map.get(attrs, :scheduled_contact_id, Map.get(attrs, "scheduled_contact_id"))),
      realized_contact_id:
        text_value(Map.get(attrs, :realized_contact_id, Map.get(attrs, "realized_contact_id"))),
      source_endpoint_id:
        text_value(
          Map.get(
            attrs,
            :source_endpoint_id,
            Map.get(attrs, "source_endpoint_id", Map.get(attrs, :source_endpoint_ref))
          )
        ),
      ground_station_id:
        text_value(
          Map.get(
            attrs,
            :ground_station_id,
            Map.get(attrs, "ground_station_id", Map.get(attrs, :antenna_id))
          )
        ),
      link_id:
        text_value(
          Map.get(
            attrs,
            :link_id,
            Map.get(attrs, "link_id", Map.get(attrs, :link_assignment_id))
          )
        ),
      adapter_key: Map.get(attrs, :adapter_key, Map.get(attrs, "adapter_key")),
      connection_state: Map.get(attrs, :connection_state, Map.get(attrs, "connection_state")),
      state: Map.get(attrs, :state, Map.get(attrs, "state")),
      normalized_state: Map.get(attrs, :normalized_state, Map.get(attrs, "normalized_state")),
      observed_at: observed_at,
      replay_run_id: text_value(Map.get(attrs, :replay_run_id, Map.get(attrs, "replay_run_id")))
    }
    |> compact()
  end

  defp operational_observable_metric_payload(attrs, observed_at) do
    observable_id =
      attrs
      |> Map.get(:observable_id, Map.get(attrs, "observable_id"))
      |> text_value!()

    resource_id =
      attrs
      |> Map.get(:resource_id, Map.get(attrs, "resource_id"))
      |> text_value!()

    scope_kind =
      attrs
      |> Map.get(:scope_kind, Map.get(attrs, "scope_kind", :transport))
      |> normalize_kind()

    %{
      observable_id: observable_id,
      resource_id: resource_id,
      scope_kind: scope_kind,
      transport_id: text_value(Map.get(attrs, :transport_id, Map.get(attrs, "transport_id"))),
      spacecraft_id: text_value(Map.get(attrs, :spacecraft_id, Map.get(attrs, "spacecraft_id"))),
      contact_id:
        text_value(
          Map.get(
            attrs,
            :contact_id,
            Map.get(
              attrs,
              "contact_id",
              Map.get(attrs, :scheduled_contact_id, Map.get(attrs, :realized_contact_id))
            )
          )
        ),
      scheduled_contact_id:
        text_value(Map.get(attrs, :scheduled_contact_id, Map.get(attrs, "scheduled_contact_id"))),
      realized_contact_id:
        text_value(Map.get(attrs, :realized_contact_id, Map.get(attrs, "realized_contact_id"))),
      source_endpoint_id:
        text_value(
          Map.get(
            attrs,
            :source_endpoint_id,
            Map.get(attrs, "source_endpoint_id", Map.get(attrs, :source_endpoint_ref))
          )
        ),
      ground_station_id:
        text_value(
          Map.get(
            attrs,
            :ground_station_id,
            Map.get(attrs, "ground_station_id", Map.get(attrs, :antenna_id))
          )
        ),
      link_id:
        text_value(
          Map.get(
            attrs,
            :link_id,
            Map.get(attrs, "link_id", Map.get(attrs, :link_assignment_id))
          )
        ),
      adapter_key: Map.get(attrs, :adapter_key, Map.get(attrs, "adapter_key")),
      value: Map.get(attrs, :value, Map.get(attrs, "value")),
      unit: Map.get(attrs, :unit, Map.get(attrs, "unit", Map.get(attrs, :value_unit))),
      downlink_bitrate: Map.get(attrs, :downlink_bitrate, Map.get(attrs, "downlink_bitrate")),
      downlink_bitrate_bps:
        Map.get(attrs, :downlink_bitrate_bps, Map.get(attrs, "downlink_bitrate_bps")),
      uplink_bitrate: Map.get(attrs, :uplink_bitrate, Map.get(attrs, "uplink_bitrate")),
      uplink_bitrate_bps:
        Map.get(attrs, :uplink_bitrate_bps, Map.get(attrs, "uplink_bitrate_bps")),
      bitrate: Map.get(attrs, :bitrate, Map.get(attrs, "bitrate")),
      snr_db: Map.get(attrs, :snr_db, Map.get(attrs, "snr_db")),
      snr: Map.get(attrs, :snr, Map.get(attrs, "snr")),
      signal_to_noise_ratio_db:
        Map.get(attrs, :signal_to_noise_ratio_db, Map.get(attrs, "signal_to_noise_ratio_db")),
      eb_n0_db: Map.get(attrs, :eb_n0_db, Map.get(attrs, "eb_n0_db")),
      ebn0_db: Map.get(attrs, :ebn0_db, Map.get(attrs, "ebn0_db")),
      energy_per_bit_to_noise_density_db:
        Map.get(
          attrs,
          :energy_per_bit_to_noise_density_db,
          Map.get(attrs, "energy_per_bit_to_noise_density_db")
        ),
      symbol_rate_sps: Map.get(attrs, :symbol_rate_sps, Map.get(attrs, "symbol_rate_sps")),
      symbol_rate: Map.get(attrs, :symbol_rate, Map.get(attrs, "symbol_rate")),
      symbols_per_second:
        Map.get(attrs, :symbols_per_second, Map.get(attrs, "symbols_per_second")),
      doppler_hz: Map.get(attrs, :doppler_hz, Map.get(attrs, "doppler_hz")),
      doppler: Map.get(attrs, :doppler, Map.get(attrs, "doppler")),
      frequency_offset_hz:
        Map.get(attrs, :frequency_offset_hz, Map.get(attrs, "frequency_offset_hz")),
      carrier_frequency_offset_hz:
        Map.get(
          attrs,
          :carrier_frequency_offset_hz,
          Map.get(attrs, "carrier_frequency_offset_hz")
        ),
      observed_at: observed_at,
      replay_run_id: text_value(Map.get(attrs, :replay_run_id, Map.get(attrs, "replay_run_id")))
    }
    |> compact()
  end

  defp operational_observable_state_source_record_kind("comms.transport.connection_state"),
    do: :connection_state_snapshot

  defp operational_observable_state_source_record_kind("ground.station.connection_state"),
    do: :connection_state_snapshot

  defp operational_observable_state_source_record_kind("link.rf_lock_state"),
    do: :link_rf_lock_state_snapshot

  defp operational_observable_state_source_record_kind("link.frame_sync_state"),
    do: :link_frame_sync_state_snapshot

  defp operational_observable_state_source_record_kind(_observable_id),
    do: :operational_observable_snapshot

  defp operational_observable_scope(payload, replay_run_id) do
    %{
      logical_source: :operational_observables,
      scope_type: payload.scope_kind,
      scope_ref: payload.resource_id,
      transport_id: Map.get(payload, :transport_id),
      spacecraft_id: Map.get(payload, :spacecraft_id),
      contact_id: Map.get(payload, :contact_id),
      scheduled_contact_id: Map.get(payload, :scheduled_contact_id),
      realized_contact_id: Map.get(payload, :realized_contact_id),
      source_endpoint_id: Map.get(payload, :source_endpoint_id),
      ground_station_id: Map.get(payload, :ground_station_id),
      link_id: Map.get(payload, :link_id),
      replay_run_id: replay_run_id
    }
    |> compact()
  end

  defp operational_observable_subject_kind(kind)
       when kind in [:ground_station, :transport, :link, :spacecraft, :contact, :source_endpoint],
       do: kind

  defp operational_observable_subject_kind(_kind), do: :capability_instance
end
