defmodule Cadence.Platform.Jobs.Contracts.Changed do
  @moduledoc """
  A durable job changed state (queued, running, completed, failed, outcome_unknown), after the
  change committed. One EventBus publish, no read: the fact carries the job. An area that shows a
  job's progress subscribes and turns it into its own read update; Platform names no area.
  """

  alias Cadence.Platform.EventBus
  alias Cadence.Platform.Jobs.Contracts.Job

  @enforce_keys [:job]
  defstruct @enforce_keys

  @type t :: %__MODULE__{job: Job.t()}

  @topic {:cadence, :jobs, :changed}

  @spec subscribe(EventBus.server()) :: :ok
  def subscribe(event_bus \\ EventBus), do: EventBus.subscribe(event_bus, @topic, self())

  @spec publish(Job.t()) :: :ok
  def publish(%Job{} = job), do: EventBus.publish(@topic, %__MODULE__{job: job})
end
