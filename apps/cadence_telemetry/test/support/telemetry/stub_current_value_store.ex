defmodule Cadence.TestSupport.StubCurrentValueStore do
  @moduledoc """
  A `CurrentValueStore` backend whose latest read is a test function (see
  `Cadence.TestSupport.StubHistoryStore`). A read with no function falls through to the
  configured backend.
  """

  @behaviour Cadence.Telemetry.Storage.CurrentValueStore

  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.TestSupport.StubHistoryStore

  def child_spec(_opts), do: nil
  def hot_path_safe?, do: true
  def record_samples(_samples), do: :ok
  def replace_value(_organization_id, _mission_id, _sample, _opts), do: :ok
  def replace_values_for_scope(_scope, _samples, _opts), do: :ok
  def latest_values_for_mission(_mission_id, _opts), do: []
  def last_receipts(_mission_id, _opts), do: %{}
  def reset, do: :ok
  def reset(_mission_id), do: :ok

  def latest_value(_mission_id, _point_id, _opts), do: nil

  def latest_value(mission_id, point_id, opts, backend_opts) do
    case Keyword.get(backend_opts, :latest) do
      nil ->
        CurrentValueStore.latest_value(
          CurrentValueStore.configured_policy(),
          mission_id,
          point_id,
          opts
        )

      fun ->
        StubHistoryStore.call(fun, mission_id, point_id, opts)
    end
  end
end
