defmodule Cadence.Platform.Jobs do
  @moduledoc """
  Durable background job queue for Cadence runtime work.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Platform.Jobs.{
    Available,
    BackgroundJobRow,
    OpenMissions,
    OutcomeResolutionRow,
    OutcomeResolutions
  }

  alias Cadence.Platform.Jobs.Contracts.{Changed, Job}
  alias Cadence.Platform.Repo

  @spec enqueue(Job.job_type(), binary(), binary(), map()) :: {:ok, Job.t()} | {:error, term()}
  def enqueue(job_type, mission_id, run_id, payload)
      when is_atom(job_type) and is_binary(mission_id) and is_binary(run_id) and is_map(payload) do
    with {:ok, job} <- insert_job(job_type, mission_id, run_id, payload) do
      Available.publish(job)
      Changed.publish(job)
      {:ok, job}
    end
  end

  @doc "Stages a job with its domain intent; publish Jobs.Available only after the outer transaction commits."
  def enqueue_in_transaction(job_type, mission_id, run_id, payload) do
    if Repo.in_transaction?(),
      do: insert_job(job_type, mission_id, run_id, payload),
      else: raise(ArgumentError, "job staging requires an enclosing transaction")
  end

  defp insert_job(job_type, mission_id, run_id, payload) do
    job =
      Job.new(%{
        mission_id: mission_id,
        job_type: job_type,
        run_id: run_id,
        payload: payload
      })

    case Repo.insert(BackgroundJobRow.changeset(job)) do
      {:ok, %BackgroundJobRow{} = background_job_row} ->
        {:ok, BackgroundJobRow.to_domain(background_job_row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Announces that a queued `job` is available, so consumers wake up and claim it."
  @spec publish_available(Job.t()) :: :ok
  def publish_available(%Job{} = job) do
    Changed.publish(job)
    Available.publish(job)
  end

  @doc "The missions with a job of this type queued or running, across all missions."
  @spec open_mission_ids(Job.job_type()) :: MapSet.t(binary())
  def open_mission_ids(job_type), do: OpenMissions.of_type(job_type)

  @doc "A mission's runs whose outcome is unknown and that nobody has decided on yet."
  @spec outcome_unknown_jobs(binary()) :: [Job.t()]
  def outcome_unknown_jobs(mission_id), do: OutcomeResolutions.open_jobs(mission_id)

  @doc "One open unknown-outcome item's job, or `:attention_item_not_found` / `:attention_item_not_open`."
  @spec fetch_outcome_unknown_job(binary(), binary()) :: {:ok, Job.t()} | {:error, atom()}
  def fetch_outcome_unknown_job(mission_id, item_id),
    do: OutcomeResolutions.fetch_open(mission_id, item_id)

  @doc "An operator's decision on an unknown-outcome run: retry it or close it."
  @spec decide_outcome_unknown(Job.t(), :retried | :closed, map(), binary() | nil) ::
          {:ok, OutcomeResolutionRow.t()} | {:error, term()}
  def decide_outcome_unknown(%Job{} = job, action, actor, note),
    do: OutcomeResolutions.decide(job, action, actor, note)

  @doc "Decisions recorded on a mission's unknown-outcome runs since `since`, newest first."
  @spec outcome_resolutions_since(binary(), DateTime.t()) :: [OutcomeResolutionRow.t()]
  def outcome_resolutions_since(mission_id, %DateTime{} = since),
    do: OutcomeResolutions.resolutions_since(mission_id, since)

  @doc "The item id of an unknown-outcome run."
  @spec outcome_unknown_item_id(Job.t()) :: binary()
  def outcome_unknown_item_id(%Job{} = job), do: OutcomeResolutions.item_id(job)

  @doc "A mission's jobs of one type that are queued or running, oldest first."
  @spec list_open_jobs(Job.job_type(), binary()) :: [Job.t()]
  def list_open_jobs(job_type, mission_id) when is_atom(job_type) and is_binary(mission_id) do
    BackgroundJobRow
    |> where(
      [row],
      row.job_type == ^Atom.to_string(job_type) and row.mission_id == ^mission_id and
        row.status in ["queued", "running"]
    )
    |> order_by([row], asc: row.inserted_at, asc: row.job_id)
    |> Repo.all()
    |> Enum.map(&BackgroundJobRow.to_domain/1)
  end

  @spec fetch_job(binary()) :: {:ok, Job.t()} | {:error, term()}
  def fetch_job(job_id) when is_binary(job_id) do
    case Repo.get(BackgroundJobRow, job_id) do
      nil ->
        {:error, :job_not_found}

      %BackgroundJobRow{} = background_job_row ->
        {:ok, BackgroundJobRow.to_domain(background_job_row)}
    end
  end

  @spec fetch_job_for_run(Job.job_type(), binary()) :: {:ok, Job.t()} | {:error, term()}
  def fetch_job_for_run(job_type, run_id) when is_atom(job_type) and is_binary(run_id) do
    case Repo.get_by(BackgroundJobRow, job_type: Atom.to_string(job_type), run_id: run_id) do
      nil ->
        {:error, :job_not_found}

      %BackgroundJobRow{} = background_job_row ->
        {:ok, BackgroundJobRow.to_domain(background_job_row)}
    end
  end

  @doc """
  `fetch_job_for_run/2` for one mission: a job of another mission (run ids are unique per job
  type across every tenant) reads as not found, so a reader can't show another tenant's job.
  """
  @spec fetch_mission_job_for_run(Job.job_type(), binary(), binary()) ::
          {:ok, Job.t()} | {:error, :job_not_found}
  def fetch_mission_job_for_run(job_type, mission_id, run_id)
      when is_atom(job_type) and is_binary(mission_id) and is_binary(run_id) do
    case fetch_job_for_run(job_type, run_id) do
      {:ok, %Job{mission_id: ^mission_id} = job} -> {:ok, job}
      _other_or_none -> {:error, :job_not_found}
    end
  end

  @spec list_jobs(Job.job_type(), binary(), keyword()) :: [Job.t()]
  def list_jobs(job_type, mission_id, opts \\ [])
      when is_atom(job_type) and is_binary(mission_id) and is_list(opts) do
    limit = Keyword.get(opts, :limit, 25)

    BackgroundJobRow
    |> where(
      [background_job_row],
      background_job_row.job_type == ^Atom.to_string(job_type) and
        background_job_row.mission_id == ^mission_id
    )
    |> order_by([background_job_row],
      desc: background_job_row.inserted_at,
      desc: background_job_row.job_id
    )
    |> maybe_limit(limit)
    |> Repo.all()
    |> Enum.map(&BackgroundJobRow.to_domain/1)
  end

  @doc "Pages deployment jobs for the exact source before applying the display limit."
  def source_deployment_page(organization_id, mission_id, source_id, page)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(source_id) and
             is_integer(page) and page in 1..1_000_000 do
    rows =
      source_deployment_query(organization_id, mission_id, source_id)
      |> order_by([row], desc: row.inserted_at, desc: row.job_id)
      |> offset(^((page - 1) * 25))
      |> limit(26)
      |> Repo.all()

    %{
      entries: rows |> Enum.take(25) |> Enum.map(&BackgroundJobRow.to_domain/1),
      page: page,
      page_size: 25,
      has_next: length(rows) > 25
    }
  end

  defp source_deployment_query(organization_id, mission_id, source_id) do
    BackgroundJobRow
    |> where(
      [row],
      row.mission_id == ^mission_id and
        (is_nil(row.organization_id) or row.organization_id == ^organization_id) and
        row.job_type in ["managed_questdb_provisioning", "tsdb_backend_lifecycle"] and
        fragment("COALESCE(?->'value', ?) ->> 'data_source_id'", row.payload, row.payload) ==
          ^source_id
    )
    |> deployment_payload_scope("organization_id", organization_id)
    |> deployment_payload_scope("mission_id", mission_id)
  end

  defp deployment_payload_scope(query, key, value) do
    where(
      query,
      [row],
      is_nil(fragment("COALESCE(?->'value', ?) ->> ?", row.payload, row.payload, ^key)) or
        fragment("COALESCE(?->'value', ?) ->> ?", row.payload, row.payload, ^key) == ^value
    )
  end

  @spec retry_failed_job(binary()) :: {:ok, Job.t()} | {:error, term()}
  def retry_failed_job(job_id) when is_binary(job_id) do
    with {:ok, %Job{status: :failed} = job} <- fetch_job(job_id),
         {:ok, %Job{} = retried_job} <-
           update_job(%Job{
             job
             | status: :queued,
               failure_reason: nil,
               started_at: nil,
               completed_at: nil
           }) do
      Available.publish(retried_job)
      {:ok, retried_job}
    else
      {:ok, %Job{} = job} ->
        {:error, {:job_not_failed, job.status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec requeue_running_job(binary(), term()) :: {:ok, Job.t()} | {:error, term()}
  def requeue_running_job(job_id, reason \\ :requeued_by_operator) when is_binary(job_id) do
    with {:ok, %Job{status: :running} = job} <- fetch_job(job_id),
         {:ok, %Job{} = requeued_job} <-
           update_job(%Job{
             job
             | status: :queued,
               failure_reason: requeue_reason(reason),
               started_at: nil,
               completed_at: nil
           }) do
      Available.publish(requeued_job)
      {:ok, requeued_job}
    else
      {:ok, %Job{} = job} ->
        {:error, {:job_not_running, job.status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp requeue_reason(reason) when is_atom(reason), do: %{"reason" => Atom.to_string(reason)}
  defp requeue_reason(reason) when is_binary(reason), do: %{"reason" => reason}
  defp requeue_reason(reason) when is_map(reason), do: reason
  defp requeue_reason(reason), do: %{"reason" => inspect(reason)}

  defp maybe_limit(query, limit) when is_integer(limit) and limit > 0, do: limit(query, ^limit)
  defp maybe_limit(query, _limit), do: query

  @doc """
  Claims up to `limit` queued jobs for the shared slots, oldest first within priority. See
  `claim_slots/2`.
  """
  @spec claim_jobs(pos_integer()) :: [Job.t()]
  def claim_jobs(limit) when is_integer(limit) and limit > 0 do
    %{shared: shared} = claim_slots(limit, 0)
    shared
  end

  @doc """
  Claims jobs for the dispatcher's free slots in one transaction (#1272):

    * `interactive`: up to `interactive_limit` priority-0 jobs (`Job.priority/1`), the slot that
      bulk work can never hold, so a person's booking never waits behind a recompute backlog;
    * `shared`: up to `shared_limit` jobs of any type by `(priority, inserted_at, job_id)`, except
      that when no bulk job is running anywhere and bulk work is queued, one of them is the oldest
      bulk job, so bulk always progresses however many bookings arrive.

  `FOR UPDATE SKIP LOCKED` keeps concurrent claims from taking the same job.
  """
  @spec claim_slots(non_neg_integer(), non_neg_integer()) :: %{
          interactive: [Job.t()],
          shared: [Job.t()]
        }
  def claim_slots(shared_limit, interactive_limit)
      when is_integer(shared_limit) and shared_limit >= 0 and is_integer(interactive_limit) and
             interactive_limit >= 0 do
    Repo.transaction(fn ->
      interactive = queued_rows([priority: 0], interactive_limit, [])
      taken = Enum.map(interactive, & &1.job_id)
      progress = bulk_progress_rows(shared_limit, taken)
      taken = taken ++ Enum.map(progress, & &1.job_id)
      shared = progress ++ queued_rows([], shared_limit - length(progress), taken)

      %{interactive: Enum.map(interactive, &claim_row/1), shared: Enum.map(shared, &claim_row/1)}
    end)
    |> case do
      {:ok, claimed} ->
        # After the claim's transaction committed: a subscriber that reads then sees `running`.
        Enum.each(claimed.interactive ++ claimed.shared, &Changed.publish/1)
        claimed

      {:error, _reason} ->
        %{interactive: [], shared: []}
    end
  end

  # One bulk job when none is running, so a stream of interactive work can't starve bulk.
  defp bulk_progress_rows(0, _taken), do: []

  defp bulk_progress_rows(_shared_limit, taken) do
    running_bulk? =
      BackgroundJobRow
      |> where([row], row.status == "running" and row.priority > 0)
      |> Repo.exists?()

    if running_bulk?,
      do: [],
      else: queued_rows([bulk: true], 1, taken)
  end

  defp queued_rows(_filter, 0, _taken), do: []

  defp queued_rows(filter, limit, taken) do
    BackgroundJobRow
    |> where([row], row.status == "queued" and row.job_id not in ^taken)
    |> priority_filter(filter)
    |> order_by([row], asc: row.priority, asc: row.inserted_at, asc: row.job_id)
    |> limit(^limit)
    |> lock("FOR UPDATE SKIP LOCKED")
    |> Repo.all()
  end

  defp priority_filter(query, priority: priority),
    do: where(query, [row], row.priority == ^priority)

  defp priority_filter(query, bulk: true), do: where(query, [row], row.priority > 0)
  defp priority_filter(query, []), do: query

  defp claim_row(%BackgroundJobRow{} = background_job_row) do
    claimed_job =
      background_job_row
      |> BackgroundJobRow.to_domain()
      |> mark_running()

    background_job_row
    |> BackgroundJobRow.changeset(claimed_job)
    |> Repo.update!()
    |> BackgroundJobRow.to_domain()
  end

  @doc false
  @spec record_execution_result(Job.t(), {:ok, term()} | {:error, term()}) ::
          {:ok, Job.t()} | {:error, term()}
  def record_execution_result(%Job{} = job, {:ok, _result}), do: complete_job(job)
  def record_execution_result(%Job{} = job, {:error, reason}), do: fail_job(job, reason)

  @doc """
  Node-start recovery for jobs left :running (11-14). A job whose type is safe to run again
  (`rerun_safe?.(job_type)`) goes back in the queue (requeued_after_restart). Any other becomes
  outcome_unknown (node_stopped_while_running): never re-run on its own; an operator decides.
  Returns `%{requeued: n, outcome_unknown: n}`.
  """
  @spec recover_running_jobs((atom() -> boolean())) :: %{
          requeued: non_neg_integer(),
          outcome_unknown: non_neg_integer()
        }
  def recover_running_jobs(rerun_safe?) when is_function(rerun_safe?, 1) do
    running =
      BackgroundJobRow
      |> where([row], row.status == "running")
      |> Repo.all()
      |> Enum.map(&BackgroundJobRow.to_domain/1)

    {safe, unsafe} = Enum.split_with(running, &rerun_safe?.(&1.job_type))

    %{
      requeued: set_recovered(safe, "queued", %{"reason" => "requeued_after_restart"}),
      outcome_unknown:
        set_recovered(unsafe, "outcome_unknown", %{
          "reason" => "outcome_unknown",
          "cause" => "node_stopped_while_running"
        })
    }
  end

  defp set_recovered([], _status, _reason), do: 0

  defp set_recovered(jobs, status, reason) do
    ids = Enum.map(jobs, & &1.job_id)
    now = DateTime.utc_now()

    # A requeued job starts afresh; an outcome_unknown one keeps when it started (the Now item
    # shows it) and records when recovery found it.
    set =
      if status == "outcome_unknown",
        do: [status: status, completed_at: now, failure_reason: %{"value" => reason}],
        else: [
          status: status,
          started_at: nil,
          completed_at: nil,
          failure_reason: %{"value" => reason}
        ]

    {count, _rows} =
      Repo.update_all(
        from(row in BackgroundJobRow, where: row.job_id in ^ids and row.status == "running"),
        set: set
      )

    status = recovered_status(status)
    Enum.each(jobs, fn %Job{} = job -> Changed.publish(%Job{job | status: status}) end)
    count
  end

  defp recovered_status("queued"), do: :queued
  defp recovered_status("outcome_unknown"), do: :outcome_unknown

  @spec requeue_running_jobs() :: non_neg_integer()
  def requeue_running_jobs do
    {count, _rows} =
      Repo.update_all(
        from(background_job_row in BackgroundJobRow,
          where: background_job_row.status == "running"
        ),
        set: [
          status: "queued",
          started_at: nil,
          failure_reason: %{"value" => %{"reason" => "requeued_after_restart"}}
        ]
      )

    count
  end

  @spec fail_worker_start(binary(), term()) :: {:ok, Job.t()} | {:error, term()}
  def fail_worker_start(job_id, reason) when is_binary(job_id) do
    with {:ok, %Job{} = job} <- fetch_job(job_id) do
      fail_job(job, {:worker_start_failed, reason})
    end
  end

  @doc """
  Fails a job whose worker exited abnormally while it was still :running (`worker_exited` with
  the exit reason). A job that already recorded its outcome is left as it is.
  """
  @spec fail_exited_worker(binary(), term()) :: {:ok, Job.t()} | :ok | {:error, term()}
  def fail_exited_worker(job_id, exit_reason) when is_binary(job_id) do
    case fetch_job(job_id) do
      {:ok, %Job{status: :running} = job} ->
        fail_job(job, {:worker_exited, inspect(exit_reason, limit: 20, printable_limit: 200)})

      {:ok, %Job{}} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp mark_running(%Job{} = job) do
    %Job{
      job
      | status: :running,
        attempt_count: job.attempt_count + 1,
        failure_reason: nil,
        started_at: DateTime.utc_now(),
        completed_at: nil
    }
  end

  defp complete_job(%Job{} = job) do
    update_job(%Job{job | status: :completed, completed_at: DateTime.utc_now()})
  end

  defp fail_job(%Job{} = job, reason) do
    update_job(%Job{
      job
      | status: :failed,
        failure_reason: reason,
        completed_at: DateTime.utc_now()
    })
  end

  defp update_job(%Job{} = job) do
    case Repo.get(BackgroundJobRow, job.job_id) do
      nil ->
        {:error, :job_not_found}

      %BackgroundJobRow{} = background_job_row ->
        case Repo.update(BackgroundJobRow.changeset(background_job_row, job)) do
          {:ok, %BackgroundJobRow{} = updated_row} ->
            updated = BackgroundJobRow.to_domain(updated_row)
            Changed.publish(updated)
            {:ok, updated}

          {:error, %Changeset{} = changeset} ->
            {:error, changeset}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end
end
