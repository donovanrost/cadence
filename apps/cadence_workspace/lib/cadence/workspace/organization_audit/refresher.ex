defmodule Cadence.Workspace.OrganizationAudit.Refresher do
  @moduledoc """
  Builds the organization audit projection outside the request (R88, DEC-R88-1).

  `request/1` is what a read does when the entries are past their bound or were never built: it
  starts one supervised build for the organization and returns at once. At most one build per
  organization is in flight. A request while one runs marks the organization dirty (a write may have
  landed after that build read its sources), and one more build runs when it ends, however many
  requests arrived meanwhile: a write is never lost, and the work stays one build in flight and one
  queued. The bound is the backstop for a missed request: the next read after it asks again.

  `refresh_now/1` is the same build, synchronous, for a caller that needs the entries now
  (tests; `config :cadence_workspace, :organization_audit_refresh, :manual` stops `request/1`
  from starting builds so a test decides when the build runs). The `:build` option (a function of
  the organization id) and `:name` replace the build and the process name, for a test.
  """

  use GenServer

  alias Cadence.Workspace.OrganizationAudit.Projection

  @tasks Cadence.Workspace.OrganizationAudit.Refresher.Tasks

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "Asks for a background build of the organization's entries; returns at once."
  @spec request(binary(), GenServer.server()) :: :ok
  def request(organization_id, server \\ __MODULE__) do
    if mode() == :background, do: GenServer.cast(server, {:request, organization_id})
    :ok
  end

  @doc "Builds the organization's entries now, in the caller (one writer at a time by the lock)."
  @spec refresh_now(binary()) :: :ok
  def refresh_now(organization_id), do: Projection.refresh(organization_id)

  @doc "The organizations being built right now."
  @spec in_flight() :: [binary()]
  def in_flight, do: GenServer.call(__MODULE__, :in_flight)

  @impl true
  def init(opts) do
    {:ok,
     %{
       refs: %{},
       dirty: MapSet.new(),
       build: Keyword.get(opts, :build, &Projection.refresh/1)
     }}
  end

  @impl true
  def handle_cast({:request, organization_id}, state) do
    if organization_id in Map.values(state.refs),
      do: {:noreply, %{state | dirty: MapSet.put(state.dirty, organization_id)}},
      else: {:noreply, start_build(state, organization_id)}
  end

  defp start_build(state, organization_id) do
    task = Task.Supervisor.async_nolink(@tasks, fn -> state.build.(organization_id) end)
    %{state | refs: Map.put(state.refs, task.ref, organization_id)}
  end

  # A build ended: the one queued for the organization (if a request came meanwhile) runs now.
  defp finished(state, ref) do
    {organization_id, refs} = Map.pop(state.refs, ref)
    state = %{state | refs: refs}

    if MapSet.member?(state.dirty, organization_id),
      do:
        start_build(
          %{state | dirty: MapSet.delete(state.dirty, organization_id)},
          organization_id
        ),
      else: state
  end

  @impl true
  def handle_call(:in_flight, _from, state), do: {:reply, Map.values(state.refs), state}

  @impl true
  def handle_info({ref, _result}, state) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, finished(state, ref)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state),
    do: {:noreply, finished(state, ref)}

  defp mode, do: Application.get_env(:cadence_workspace, :organization_audit_refresh, :background)
end
