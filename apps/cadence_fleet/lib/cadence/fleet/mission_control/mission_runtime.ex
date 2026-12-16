defmodule Cadence.Fleet.MissionControl.MissionRuntime do
  @moduledoc """
  One mission's control tree: the `ScidRoutes` and mission reconcilers Fleet owns, then the
  registered mission processes (`Cadence.Fleet.MissionControl.MissionProcesses`) in registration order.
  """

  use Supervisor

  alias Cadence.Fleet.MissionControl.MissionProcesses
  alias Cadence.Fleet.Supervisor.ProcessNamespace
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace

  def start_link(mission_id) when is_binary(mission_id) do
    start_link([], mission_id)
  end

  def start_link(runtime_opts, mission_id) when is_list(runtime_opts) and is_binary(mission_id) do
    process_namespace = process_namespace(runtime_opts)

    Supervisor.start_link(__MODULE__, {mission_id, runtime_opts},
      name: runtime_name(process_namespace, mission_id)
    )
  end

  @impl true
  def init({mission_id, runtime_opts}) do
    process_namespace = process_namespace(runtime_opts)
    runtime_process_namespace = runtime_process_namespace(runtime_opts)

    children =
      [
        # Before the reconciler: it pushes the routes of a generation before applying it.
        {Cadence.Fleet.ScidRoutes.Reconciler,
         runtime_opts
         |> Keyword.get(:scid_routes_opts, [])
         |> Keyword.merge(
           mission_id: mission_id,
           process_namespace: process_namespace,
           runtime_process_namespace: runtime_process_namespace
         )},
        {Cadence.Fleet.MissionControl.Reconciler,
         reconciler_opts(runtime_opts,
           mission_id: mission_id,
           process_namespace: process_namespace,
           runtime_process_namespace: runtime_process_namespace
         )}
      ] ++
        MissionProcesses.children(mission_id, %{
          process_namespace: process_namespace,
          runtime_process_namespace: runtime_process_namespace,
          runtime_opts: runtime_opts
        })

    Supervisor.init(children, strategy: :one_for_one)
  end

  def init(mission_id) when is_binary(mission_id), do: init({mission_id, []})

  @spec runtime_name(binary()) :: {:via, Registry, {module(), term()}}
  def runtime_name(mission_id), do: runtime_name(ProcessNamespace.default(), mission_id)

  @spec runtime_name(ProcessNamespace.t(), binary()) :: {:via, Registry, {atom(), term()}}
  def runtime_name(%ProcessNamespace{} = process_namespace, mission_id),
    do: ProcessNamespace.via(process_namespace, {:mission_control_runtime, mission_id})

  @spec contact_scheduler_name(binary()) :: {:via, Registry, {module(), term()}}
  def contact_scheduler_name(mission_id),
    do: contact_scheduler_name(ProcessNamespace.default(), mission_id)

  @spec contact_scheduler_name(ProcessNamespace.t(), binary()) ::
          {:via, Registry, {atom(), term()}}
  def contact_scheduler_name(%ProcessNamespace{} = process_namespace, mission_id),
    do: ProcessNamespace.via(process_namespace, {:contact_scheduler, mission_id})

  @spec scid_routes_reconciler_name(ProcessNamespace.t(), binary()) ::
          {:via, Registry, {atom(), term()}}
  def scid_routes_reconciler_name(%ProcessNamespace{} = process_namespace, mission_id),
    do: ProcessNamespace.via(process_namespace, {:scid_routes_reconciler, mission_id})

  @spec reconciler_name(binary()) :: {:via, Registry, {module(), term()}}
  def reconciler_name(mission_id), do: reconciler_name(ProcessNamespace.default(), mission_id)

  @spec reconciler_name(ProcessNamespace.t(), binary()) :: {:via, Registry, {atom(), term()}}
  def reconciler_name(%ProcessNamespace{} = process_namespace, mission_id) do
    ProcessNamespace.via(process_namespace, {:mission_runtime_reconciler, mission_id})
  end

  defp reconciler_opts(runtime_opts, required_opts) do
    runtime_opts
    |> Keyword.get(:reconciler_opts, [])
    |> Keyword.merge(required_opts)
  end

  defp process_namespace(runtime_opts) do
    Keyword.get_lazy(runtime_opts, :process_namespace, &ProcessNamespace.default/0)
  end

  defp runtime_process_namespace(runtime_opts) do
    Keyword.get_lazy(
      runtime_opts,
      :runtime_process_namespace,
      &RuntimeProcessNamespace.default/0
    )
  end
end
