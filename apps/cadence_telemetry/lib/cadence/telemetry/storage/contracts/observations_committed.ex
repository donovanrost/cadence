defmodule Cadence.Telemetry.Storage.Contracts.ObservationsCommitted do
  @moduledoc """
  Data-plane fact emitted after a canonical telemetry observation batch commits.

  One fact describes one write batch for one source key (data source, binding, realm, replay
  run): the observables and spacecraft it touched and one time-range hull per axis. It names no
  downstream cache, projection, or dashboard consumer.

  `spacecraft_ids` is `:all` when an observation carries no spacecraft or the batch touched more
  than `max_spacecraft_ids/0` of them: a reader that cannot narrow must treat the write as
  concerning every spacecraft.
  """

  @max_spacecraft_ids 1_000

  @doc "The most spacecraft a fact names before it says `:all`."
  @spec max_spacecraft_ids() :: pos_integer()
  def max_spacecraft_ids, do: @max_spacecraft_ids

  @type time_range :: %{
          required(:axis) => atom(),
          required(:from) => DateTime.t(),
          required(:to) => DateTime.t()
        }

  @type t :: %__MODULE__{
          organization_id: binary() | nil,
          mission_id: binary(),
          data_source_id: binary() | nil,
          binding_id: binary() | nil,
          realm: atom() | binary() | nil,
          replay_run_id: binary() | nil,
          observable_ids: [binary()],
          spacecraft_ids: [binary()] | :all,
          time_ranges: [time_range()],
          evidence_ref: map(),
          committed_at: DateTime.t()
        }

  @enforce_keys [
    :organization_id,
    :mission_id,
    :data_source_id,
    :binding_id,
    :realm,
    :replay_run_id,
    :observable_ids,
    :spacecraft_ids,
    :time_ranges,
    :evidence_ref,
    :committed_at
  ]
  defstruct @enforce_keys
end
