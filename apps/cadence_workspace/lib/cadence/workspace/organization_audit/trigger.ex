defmodule Cadence.Workspace.OrganizationAudit.Trigger do
  @moduledoc """
  Starts an organization's audit build when an audited record was written (R108c, DEC-R88-2).

  Areas publish `Cadence.Platform.Audited` after a write; this process subscribes and turns the
  facts of one organization into at most one `Refresher.request/1` per window. The first fact of an
  organization starts a timer of `debounce_ms` (default 300); a later fact inside the window moves
  the end out by `debounce_ms` again (trailing debounce) but never past `max_wait_ms` (default
  1,000) after the first fact, so a steady stream of writes cannot starve the build. Organizations
  do not share timers. The Refresher keeps a request that arrives during a build and runs one more
  build after it, so a write is never lost.

  `config :cadence_workspace, :organization_audit_debounce_ms` and
  `:organization_audit_max_wait_ms` set the two bounds. The `:request` option replaces the call to
  the Refresher (a test).
  """

  use GenServer

  alias Cadence.Platform.Audited
  alias Cadence.Platform.EventBus
  alias Cadence.Workspace.OrganizationAudit.Refresher

  @topic {:cadence, :platform, :audited}
  @debounce_ms 300
  @max_wait_ms 1_000

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(opts) do
    :ok = Audited.subscribe(Keyword.get(opts, :event_bus, EventBus))

    {:ok,
     %{
       timers: %{},
       debounce_ms: ms(opts, :debounce_ms, :organization_audit_debounce_ms, @debounce_ms),
       max_wait_ms: ms(opts, :max_wait_ms, :organization_audit_max_wait_ms, @max_wait_ms),
       request: Keyword.get(opts, :request, &Refresher.request/1)
     }}
  end

  @impl true
  def handle_cast({:cadence_fact, @topic, %Audited{organization_id: id}}, state),
    do: {:noreply, note(state, id)}

  @impl true
  def handle_call({:cadence_fact, @topic, %Audited{organization_id: id}}, _from, state),
    do: {:reply, :ok, note(state, id)}

  @impl true
  def handle_info({:fire, organization_id, ref}, state) do
    case state.timers do
      %{^organization_id => %{ref: ^ref}} ->
        state.request.(organization_id)
        {:noreply, %{state | timers: Map.delete(state.timers, organization_id)}}

      _superseded ->
        {:noreply, state}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp note(state, organization_id) do
    now = System.monotonic_time(:millisecond)

    {first_at, old} =
      case state.timers do
        %{^organization_id => %{first_at: first_at, timer: timer}} -> {first_at, timer}
        _none -> {now, nil}
      end

    if old, do: Process.cancel_timer(old)

    # Trailing: wait `debounce_ms` after this fact, but never past `max_wait_ms` after the first.
    delay = max(min(state.debounce_ms, first_at + state.max_wait_ms - now), 0)
    ref = make_ref()
    timer = Process.send_after(self(), {:fire, organization_id, ref}, delay)
    entry = %{timer: timer, ref: ref, first_at: first_at}

    %{state | timers: Map.put(state.timers, organization_id, entry)}
  end

  defp ms(opts, key, config_key, default),
    do:
      Keyword.get_lazy(opts, key, fn ->
        Application.get_env(:cadence_workspace, config_key, default)
      end)
end
