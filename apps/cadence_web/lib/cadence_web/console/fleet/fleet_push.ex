defmodule CadenceWeb.Console.Fleet.FleetPush do
  @moduledoc """
  The opt-in `fleet` push for `CadenceWeb.Console.Workspace.MissionChannel`.

  After the client sends `fleet:subscribe`, the channel replies `ok` at once and then pushes one
  full snapshot (`full: true`, `seq: 1`), and then deltas with `seq` increasing by one per push.

  **No row bodies (R50a).** A push carries the mission's envelope (counts, commands, limits,
  planes) and `layout` rows (`FleetJSON.layout_row/1`: id, SCID, name, plane, slot, phase, state,
  in contact): every spacecraft on the snapshot, the changed ones on a delta. The full row (worst
  point, violating points, contact times) is read again with `GET /fleet`, one throttled page per
  material push. The source's diff runs on full rows, so a change that leaves the layout row as it
  was (a point turning worse, say) is pushed too. Contract: `docs/apogee/api/realtime.md`.

  The fleet itself is read once per mission by `CadenceWeb.Console.Fleet.FleetSource` (#797), not per
  socket. The source owns the timing: material changes (state, limits, worst point, profile,
  geometry, the `stale` flag) arrive within about a second of an `alarms`, `spacecraft`,
  `commanding`, `limits` or `contacts` change, and a tick every 10 s batches rows whose only
  change is `last_received_at` into the `heard` map. The tick always pushes, possibly with no
  rows, so it doubles as a heartbeat. The source diffs each read once (R105a) and sends every socket
  the same delta; this module keeps what is per socket: `seq`, the source's `epoch` and `version`
  it last followed (no rows, no diff), and the viewer's command counts. A delta that does not
  follow the version, or comes from another epoch (the source restarted), is answered with a full
  snapshot at `seq: 1`.

  The `:fleet` assign is `nil` (off); `:pending` (subscribed, the subscription to the source
  queued so the reply never waits on it); or a map with the source's monitor ref, `seq`, `epoch`
  and `version`. `epoch` is `nil` while waiting for the source's first delta, which is answered with
  the snapshot.
  """

  alias Cadence.Commanding.CommandCounts
  alias CadenceWeb.Console.Fleet.FleetJSON
  alias CadenceWeb.Console.Fleet.FleetSource
  alias CadenceWeb.Observability.RequestCost
  alias Phoenix.{Channel, Socket}

  @material_resources ~w(alarms spacecraft commanding limits contacts)

  @type message ::
          :fleet_snapshot
          | {:fleet_delta, map()}
          | {:DOWN, reference(), :process, pid(), term()}

  @spec join(Socket.t()) :: Socket.t()
  def join(socket), do: Socket.assign(socket, :fleet, nil)

  @doc """
  Starts the push: queues the subscription to the source (`:fleet_snapshot`, handled after the
  reply) and marks the socket `:pending`. Subscribing again is a no-op.
  """
  @spec subscribe(Socket.t()) :: Socket.t()
  def subscribe(%Socket{assigns: %{fleet: fleet}} = socket)
      when fleet == :pending or is_map(fleet),
      do: socket

  def subscribe(socket) do
    send(self(), :fleet_snapshot)
    Socket.assign(socket, :fleet, :pending)
  end

  @spec unsubscribe(Socket.t()) :: Socket.t()
  def unsubscribe(%Socket{assigns: %{fleet: %{source: ref}}} = socket) do
    Process.demonitor(ref, [:flush])
    FleetSource.unsubscribe(socket.assigns.organization_id, socket.assigns.mission_id)
    Socket.assign(socket, :fleet, nil)
  end

  # A queued subscription is then dropped (handle/2 sees nil).
  def unsubscribe(%Socket{assigns: %{fleet: :pending}} = socket),
    do: Socket.assign(socket, :fleet, nil)

  def unsubscribe(socket), do: socket

  @doc "Tells the mission's source about a change when `resource` affects the fleet."
  @spec note(Socket.t(), binary()) :: Socket.t()
  def note(%Socket{assigns: %{fleet: %{}}} = socket, resource)
      when resource in @material_resources do
    FleetSource.note(socket.assigns.organization_id, socket.assigns.mission_id)
    socket
  end

  def note(socket, _resource), do: socket

  @doc """
  Handles the push's own messages: the queued subscription, the source's loads, and the source
  going down (then the channel subscribes again and carries on from its `seq`).
  """
  @spec handle(message(), Socket.t()) :: Socket.t()
  def handle(:fleet_snapshot, %Socket{assigns: %{fleet: :pending}} = socket),
    do: follow(socket)

  # Unsubscribed before it ran, or already following: nothing to do.
  def handle(:fleet_snapshot, socket), do: socket

  # The source's delta: applied when it follows what this socket last pushed (same epoch, `from`
  # is its version), dropped when it is older, and answered with a full snapshot otherwise (a socket
  # still waiting for its first one, a missed version, another epoch after a source restart).
  def handle({:fleet_delta, delta}, %Socket{assigns: %{fleet: %{} = fleet}} = socket) do
    cond do
      fleet.epoch == delta.epoch and delta.version <= fleet.version -> socket
      fleet.epoch == delta.epoch and delta.from == fleet.version -> apply_delta(socket, delta)
      true -> restart(socket)
    end
  end

  def handle(
        {:DOWN, ref, :process, _pid, _reason},
        %Socket{assigns: %{fleet: %{source: ref}}} = socket
      ),
      do: follow(socket)

  # A load that was already on its way when the socket unsubscribed.
  def handle(_message, socket), do: socket

  # Subscribes to the mission's source and starts at once when it has a fresh read to share. A
  # socket that waits (`epoch: nil`) takes its snapshot when the next delta arrives.
  defp follow(socket) do
    {source, latest} =
      FleetSource.subscribe(socket.assigns.organization_id, socket.assigns.mission_id)

    seq = socket.assigns.fleet |> position() |> Map.fetch!(:seq)
    waiting = %{seq: seq, epoch: nil, version: 0, source: Process.monitor(source)}
    socket = Socket.assign(socket, :fleet, waiting)

    case latest do
      nil -> socket
      snapshot -> start(socket, snapshot)
    end
  end

  defp position(%{seq: _seq} = fleet), do: fleet
  defp position(_pending), do: %{seq: 0}

  # A full snapshot from the source's latest position, or wait for the next delta.
  defp restart(socket) do
    case FleetSource.snapshot(socket.assigns.organization_id, socket.assigns.mission_id) do
      nil -> socket
      snapshot -> start(socket, snapshot)
    end
  end

  # The full snapshot (seq 1).
  defp start(socket, %{epoch: epoch, version: version, shared: shared}) do
    snapshot =
      RequestCost.channel(:snapshot, "fleet", __MODULE__, fn -> with_commands(socket, shared) end)

    Channel.push(
      socket,
      "fleet",
      snapshot
      |> lean(snapshot.spacecraft)
      |> Map.merge(%{seq: 1, full: true, heard: %{}, removed: []})
    )

    :telemetry.execute(
      [:cadence_web, :console, :fleet_push, :apply],
      %{rows_compared: 0, rows: length(snapshot.spacecraft)},
      %{mission_id: socket.assigns.mission_id, full: true}
    )

    update_fleet(socket, &%{&1 | seq: 1, epoch: epoch, version: version})
  end

  # A delta, pushed as this socket's next: the rows it lists, nothing compared (the source diffed
  # the read once for every socket). A delta with nothing to say outside a tick is not pushed.
  defp apply_delta(%Socket{assigns: %{fleet: fleet}} = socket, delta) do
    if delta.changed == [] and delta.heard == %{} and delta.removed == [] and not delta.tick do
      update_fleet(socket, &%{&1 | version: delta.version})
    else
      seq = fleet.seq + 1

      payload =
        socket
        |> with_commands(delta.envelope)
        |> lean(delta.changed)
        |> Map.merge(%{seq: seq, full: false, heard: delta.heard, removed: delta.removed})

      Channel.push(socket, "fleet", payload)

      :telemetry.execute(
        [:cadence_web, :console, :fleet_push, :apply],
        %{rows_compared: 0, rows: length(delta.changed)},
        %{mission_id: socket.assigns.mission_id, full: false}
      )

      update_fleet(socket, &%{&1 | seq: seq, version: delta.version})
    end
  end

  # The push body: the envelope and the layout rows of `rows`, never the rows themselves.
  defp lean(payload, rows),
    do:
      payload
      |> Map.delete(:spacecraft)
      |> Map.put(:layout, Enum.map(rows, &FleetJSON.layout_row/1))

  # The viewer's own counts: `awaiting_viewer` leaves out what they requested themselves.
  defp with_commands(%Socket{assigns: %{scope: scope, mission_id: mission_id}}, shared),
    do:
      Map.put(
        shared,
        :commands,
        CommandCounts.load(scope.organization_id, mission_id, scope.user.user_id)
      )

  defp update_fleet(socket, fun), do: Socket.assign(socket, :fleet, fun.(socket.assigns.fleet))
end
