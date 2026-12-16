defmodule Cadence.Fleet.MissionControl.Contracts.MissionProcess do
  @moduledoc """
  A process another area runs inside one mission's control tree (ADR-026 section 3, D-6).

  Fleet owns the per-mission supervisor (`Cadence.Fleet.MissionControl.MissionRuntime`). It starts its
  own `ScidRoutes` and mission reconcilers, then one child per registered mission process, in
  registration order (`config :cadence_fleet, :mission_processes`, read by
  `Cadence.Fleet.MissionControl.MissionProcesses`). Fleet names no implementation: the delivery
  listeners (Ground network) and the contact scheduler (Contacts) register themselves.

  Inversion (DEC-SP-4): config :cadence_fleet, :mission_processes

  `ctx` is a map with `:process_namespace` (the mission control namespace), `:runtime_process_namespace`
  (the mission runtime's) and `:runtime_opts` (the options the mission supervisor was started with,
  where an implementation finds its own: `:delivery_listener_opts`, `:contact_scheduler_opts`).
  `await_settled/2` is given only the `:process_namespace`.
  """

  alias Cadence.Fleet.ProcessNamespace
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace

  @type ctx :: %{
          process_namespace: ProcessNamespace.t(),
          runtime_process_namespace: RuntimeProcessNamespace.t(),
          runtime_opts: keyword()
        }

  @type settle_ctx :: %{
          required(:process_namespace) => ProcessNamespace.t(),
          optional(atom()) => term()
        }

  @doc "The key of this process in the result of `Cadence.Fleet.MissionControl.await_settled/2`."
  @callback key() :: atom()

  @doc "The supervision child for one mission, or `nil` when this process is disabled."
  @callback child_spec(mission_id :: binary(), ctx()) :: Supervisor.child_spec() | tuple() | nil

  @doc """
  Waits for the work this process has in flight. The result is reported under `key/0`. A process
  with nothing to wait for does not implement the callback.
  """
  @callback await_settled(settle_ctx(), mission_id :: binary()) ::
              {:ok, term()} | {:error, term()}

  @optional_callbacks await_settled: 2
end
