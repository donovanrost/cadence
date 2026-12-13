defmodule Cadence.Platform.Jobs.Contracts.Job do
  @moduledoc """
  Durable background job state for Cadence runtime work.
  """

  alias Cadence.Boundary.Ids

  # outcome_unknown: a job whose real outcome was lost (it ran before the 11-14 jobs fix, or was
  # left :running at a node stop and isn't safe to run again). Never retried automatically.
  @type status :: :queued | :running | :completed | :failed | :outcome_unknown
  @type job_type ::
          :contact_schedule_operation
          | :replay_telemetry_scope
          | :telemetry_latest_value_rebuild
          | :derived_telemetry_evaluation
          | :derived_telemetry_latest_value_rebuild
          | :telemetry_limit_evaluation
          | :telemetry_latest_limit_state_refresh
          | :telemetry_latest_limit_state_rebuild
          | :mission_event_rebuild
          | :catalog_import_run
          | :managed_questdb_provisioning
          | :tsdb_backend_lifecycle
          | :pass_prediction
          | :ephemeris_upload

  @typedoc "0: a person's request is waiting on the job (interactive); 1: bulk recompute (#1272)."
  @type priority :: 0 | 1

  @interactive [:contact_schedule_operation]

  @doc """
  The claim priority of a job type (#1272): interactive work a person is waiting on (a booking's
  contact schedule operation) is 0 and claimed ahead of bulk recompute (pass prediction, uploads,
  imports, rebuilds), which is 1. The dispatcher also keeps one slot for priority 0 only.
  """
  @spec priority(job_type()) :: priority()
  def priority(job_type) when job_type in @interactive, do: 0
  def priority(job_type) when is_atom(job_type), do: 1

  @type t :: %__MODULE__{
          job_id: binary(),
          mission_id: binary(),
          job_type: job_type(),
          run_id: binary(),
          status: status(),
          payload: map(),
          attempt_count: non_neg_integer(),
          failure_reason: term() | nil,
          started_at: DateTime.t() | nil,
          completed_at: DateTime.t() | nil
        }

  defstruct [
    :job_id,
    :mission_id,
    :job_type,
    :run_id,
    :status,
    :payload,
    :attempt_count,
    :failure_reason,
    :started_at,
    :completed_at
  ]

  @spec new(map()) :: t()
  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      job_id: Map.get(attrs, :job_id, Ids.new("job")),
      mission_id: Map.fetch!(attrs, :mission_id),
      job_type: Map.fetch!(attrs, :job_type),
      run_id: Map.fetch!(attrs, :run_id),
      status: Map.get(attrs, :status, :queued),
      payload: Map.get(attrs, :payload, %{}),
      attempt_count: Map.get(attrs, :attempt_count, 0),
      failure_reason: Map.get(attrs, :failure_reason),
      started_at: Map.get(attrs, :started_at),
      completed_at: Map.get(attrs, :completed_at)
    }
  end
end
