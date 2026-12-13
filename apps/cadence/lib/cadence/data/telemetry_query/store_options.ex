defmodule Cadence.Data.TelemetryQuery.StoreOptions do
  @moduledoc false
  # Turns a `Query` and its `Target` into the keyword options the telemetry stores take.
  # Keys with a nil or empty value are left out, as the stores treat absence as "no constraint".

  alias Cadence.Data.Telemetry.Contracts.SelectionPolicy
  alias Cadence.Data.TelemetryQuery.Contracts.{Query, Target}

  @spec history(Query.t(), Target.t()) :: keyword()
  def history(%Query{} = query, %Target{} = target) do
    [
      realm: query.realm,
      replay_run_id: query.replay_run_id,
      data_source_id: target.data_source_id,
      source_binding_id: target.binding_id,
      dataset: target.dataset,
      spacecraft_id: query.spacecraft_id,
      source_endpoint_ids: query.source_endpoint_ids,
      limit: query.limit,
      order: query.order
    ]
    |> Kernel.++(time(query))
    |> present()
    |> Kernel.++(selection(query))
    |> Kernel.++(connection(target))
  end

  @spec decimated(Query.t(), Target.t()) :: keyword()
  def decimated(%Query{} = query, %Target{} = target) do
    decimation =
      [
        target_points: query.target_points,
        bucket_width_ms: query.bucket_width_ms,
        decimation: :native_min_max_envelope
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    history(query, target) ++ decimation
  end

  @spec latest(Query.t(), Target.t()) :: keyword()
  def latest(%Query{} = query, %Target{} = target) do
    [
      realm: query.realm,
      replay_run_id: query.replay_run_id,
      data_source_id: target.data_source_id,
      source_binding_id: target.binding_id,
      dataset: target.dataset,
      spacecraft_id: query.spacecraft_id,
      source_endpoint_ids: query.source_endpoint_ids,
      to_receipt_time: query.to
    ]
    |> Kernel.++(selection(query))
    |> Kernel.++(connection(target))
    |> present()
  end

  @spec watermark(Query.t(), Target.t()) :: keyword()
  def watermark(%Query{} = query, %Target{} = target) do
    [
      realm: query.realm,
      data_source_id: target.data_source_id,
      source_binding_id: target.binding_id,
      dataset: target.dataset,
      replay_run_id: query.replay_run_id,
      spacecraft_id: query.spacecraft_id,
      source_endpoint_ids: query.source_endpoint_ids,
      from_receipt_time: query.from,
      to_receipt_time: query.to
    ]
    |> Kernel.++(selection(query))
    |> Kernel.++(connection(target))
    |> present()
  end

  @doc "The scope an observation identity state lookup is bound to."
  @spec identity_state_lookup(Query.t(), Target.t()) :: keyword()
  def identity_state_lookup(%Query{} = query, %Target{} = target) do
    present(
      organization_id: query.organization_id,
      mission_id: query.mission_id,
      realm: query.realm,
      replay_run_id: query.replay_run_id,
      data_source_id: target.data_source_id,
      binding_id: target.binding_id
    )
  end

  defp time(%Query{time_axis: :generation_time} = query) do
    [time_axis: :generation_time, from_observed_at: query.from, to_observed_at: query.to]
  end

  defp time(%Query{} = query) do
    [time_axis: :receipt_time, from_receipt_time: query.from, to_receipt_time: query.to]
  end

  defp selection(%Query{} = query) do
    [selection_view: query.selection_view, validity_state: query.validity_state]
    |> present()
    |> SelectionPolicy.query_opts()
  end

  defp connection(%Target{} = target) do
    [
      http_endpoint: target.http_endpoint,
      headers: target.headers,
      source_connection_profile: target.connection_profile,
      source_connection_material: target.connection_material
    ]
    |> Enum.reject(fn
      {_key, nil} -> true
      {_key, ""} -> true
      {_key, []} -> true
      _entry -> false
    end)
  end

  defp present(opts) do
    Enum.reject(opts, fn {_key, value} -> is_nil(value) or value == "" end)
  end
end
