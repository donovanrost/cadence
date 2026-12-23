defmodule Cadence.DataConnections.DataSourceViews do
  @moduledoc """
  Read boundary for desired and observed Data Sources state.

  Callers receive domain values rather than persistence rows and never need to
  know which plane owns the authoritative write or projection.
  """

  alias Cadence.DataConnections.SourceHealth
  alias Cadence.DataConnections.SourceWatermarks

  alias Cadence.DataConnections.DataSourceCredentials
  alias Cadence.DataConnections.DataSources, as: Definitions
  alias Cadence.DataConnections.DataSourceViews.Inventory

  defdelegate source_inventory_page(organization_id, mission_id, page, source_id \\ nil),
    to: Inventory,
    as: :sources

  defdelegate binding_inventory_page(organization_id, mission_id, page, source_id \\ nil),
    to: Inventory,
    as: :bindings

  defdelegate source_event_page(organization_id, mission_id, page, source_id),
    to: Inventory,
    as: :source_events

  defdelegate binding_event_page(organization_id, mission_id, page, binding_id),
    to: Inventory,
    as: :binding_events

  defdelegate default_managed_data_source(), to: Definitions
  defdelegate default_limits_data_source(), to: Definitions
  defdelegate default_operational_observables_data_source(), to: Definitions
  defdelegate default_events_data_source(), to: Definitions
  defdelegate default_flight_telemetry_binding(), to: Definitions
  defdelegate default_flight_limits_binding(), to: Definitions
  defdelegate default_flight_operational_observables_binding(), to: Definitions
  defdelegate default_flight_events_binding(), to: Definitions

  defdelegate fetch_data_source(data_source_id), to: Definitions
  defdelegate fetch_data_binding(binding_id), to: Definitions

  defdelegate fetch_credential_reference(organization_id, credentials_ref),
    to: DataSourceCredentials,
    as: :fetch_reference

  defdelegate resolve_credential(organization_id, credentials_ref, opts),
    to: DataSourceCredentials,
    as: :resolve

  defdelegate resolve_credential_material(organization_id, credentials_ref, opts),
    to: DataSourceCredentials,
    as: :resolve_material

  defdelegate list_data_sources(organization_id \\ nil, mission_id \\ nil), to: Definitions
  defdelegate list_data_bindings(organization_id \\ nil, mission_id \\ nil), to: Definitions

  defdelegate list_data_binding_events(binding_id, opts \\ []), to: Definitions

  defdelegate list_data_binding_intervals(
                organization_id \\ nil,
                mission_id \\ nil,
                opts \\ []
              ),
              to: Definitions

  defdelegate list_data_realms(organization_id \\ nil, mission_id \\ nil, opts \\ []),
    to: Definitions

  defdelegate fetch_source_health_status(source_health_key), to: SourceHealth

  defdelegate fetch_source_health_for_identity(identity),
    to: SourceHealth,
    as: :fetch_status_for_identity

  defdelegate list_source_health_events(organization_id, mission_id, opts \\ []),
    to: SourceHealth

  defdelegate list_source_health_statuses(organization_id, mission_id, opts \\ []),
    to: SourceHealth

  # Watermarks are coalesced in memory and written in bulk (#690): each read first writes the
  # mission's pending window, so a read on this node sees what the node has observed. The data
  # plane's entry point does the write; the watermark store itself knows nothing of it.
  def fetch_source_watermark_status(source_watermark_key) do
    SourceWatermarks.flush_key(source_watermark_key)
    SourceWatermarks.fetch_source_watermark_status(source_watermark_key)
  end

  def fetch_source_watermark_for_identity(identity) do
    SourceWatermarks.flush_mission(Map.get(identity, :mission_id))
    SourceWatermarks.fetch_status_for_identity(identity)
  end

  @doc "When data last arrived per data source: a read that overlays the pending window, no flush."
  defdelegate latest_receipts_by_source(organization_id, mission_id), to: SourceWatermarks

  def list_source_watermark_events(organization_id, mission_id, opts \\ []) do
    SourceWatermarks.flush_mission(mission_id)
    SourceWatermarks.list_source_watermark_events(organization_id, mission_id, opts)
  end

  def list_source_watermark_statuses(organization_id, mission_id, opts \\ []) do
    SourceWatermarks.flush_mission(mission_id)
    SourceWatermarks.list_source_watermark_statuses(organization_id, mission_id, opts)
  end

  defdelegate fetch_data_binding_event(organization_id, mission_id, event_id), to: Definitions
  defdelegate fetch_source_health_event(organization_id, mission_id, event_id), to: SourceHealth

  def fetch_source_watermark_event(organization_id, mission_id, event_id) do
    SourceWatermarks.flush_mission(mission_id)
    SourceWatermarks.fetch_source_watermark_event(organization_id, mission_id, event_id)
  end
end
