defmodule Cadence.Management.Configuration.Participants do
  @moduledoc """
  Registry and fan-out of the activation participants
  (`Cadence.Management.Configuration.Contracts.ActivationParticipant`), configured with
  `config :cadence_management, :activation_participants, [Module, ...]`.

  The list order is the registration order. The change-set engine and the apply reach every area
  only through this module, so they have no compile-time dependency on the areas. The order of the
  composition is ground network, fleet, contacts, commanding, telemetry: it reproduces the order
  the kinds had in the one global list.
  """

  alias Cadence.Boundary.Modules
  alias Cadence.Management.Configuration.Contracts.FleetDelta

  @phases [:entity, :derived, :holds]
  @transport_uses %{
    routes: %{count: 0, items: []},
    profile_routes: %{count: 0, items: []},
    booked_passes: %{count: 0, next_at: nil},
    listening_now: %{count: 0, items: []},
    transports: %{count: 0, items: []}
  }

  # Optional callbacks are probed with `exports?/3`, which is false for a module that isn't
  # loaded yet, so every participant is loaded here.
  @spec all() :: [module()]
  def all do
    participants = Application.get_env(:cadence_management, :activation_participants, [])
    Enum.each(participants, &Code.ensure_loaded!/1)
    participants
  end

  @doc "Every participant's kinds with their phase, ordered by phase and then by registration."
  @spec kinds() :: [{module(), atom()}]
  def kinds do
    all()
    |> Enum.flat_map(& &1.config_kinds())
    |> Enum.with_index()
    |> Enum.sort_by(fn {{_kind, phase}, index} ->
      {Enum.find_index(@phases, &(&1 == phase)), index}
    end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  The holds of every participant (in registration order) and the first refusal, as
  `{:error, reason}` or `:ok`. `delta.mode` says which is computed.
  """
  @spec assess(String.t(), String.t(), FleetDelta.t()) :: %{
          holds: [map()],
          refusals: [term()]
        }
  def assess(organization_id, mission_id, %FleetDelta{} = delta) do
    results =
      for participant <- all(),
          Modules.exports?(participant, :assess, 3),
          do: participant.assess(organization_id, mission_id, delta)

    %{
      holds: Enum.flat_map(results, & &1.holds),
      refusals: Enum.flat_map(results, & &1.refusals)
    }
  end

  @doc "`:ok`, or `{:error, reason}` for the first refusal of an apply."
  @spec refusal(String.t(), String.t(), FleetDelta.t()) :: :ok | {:error, term()}
  def refusal(organization_id, mission_id, %FleetDelta{} = delta) do
    case assess(organization_id, mission_id, FleetDelta.for_apply(delta)) do
      %{refusals: [reason | _]} -> {:error, reason}
      _none -> :ok
    end
  end

  @doc """
  Runs every participant's `on_apply/5` for `stage` inside the apply transaction. `{:ok, outputs}`
  (`%{participant_key => output}`), or the first `{:error, reason}`.
  """
  @spec on_apply(atom(), String.t(), String.t(), FleetDelta.t(), map()) ::
          {:ok, %{atom() => term()}} | {:error, term()}
  def on_apply(stage, organization_id, mission_id, %FleetDelta{} = delta, ctx) do
    Enum.reduce_while(all(), {:ok, %{}}, fn participant, {:ok, outputs} ->
      if Modules.exports?(participant, :on_apply, 5) do
        case participant.on_apply(stage, organization_id, mission_id, delta, ctx) do
          :ok -> {:cont, {:ok, outputs}}
          {:ok, output} -> {:cont, {:ok, Map.put(outputs, participant.key(), output)}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      else
        {:cont, {:ok, outputs}}
      end
    end)
  end

  @doc """
  Runs every participant's `after_activation/3` in registration order. `applied` carries the
  `:stage`, the participants' `:outputs`, the apply's `:impacts` and what the stage needs. The first
  error is returned; later participants still run, because each announcement is independent.
  """
  @spec after_activation(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def after_activation(organization_id, mission_id, applied) do
    all()
    |> Enum.filter(&Modules.exports?(&1, :after_activation, 3))
    |> Enum.map(& &1.after_activation(organization_id, mission_id, applied))
    |> Enum.find(:ok, &(&1 != :ok))
  end

  @doc """
  What uses `subject`, merged over the participants: `%{id => %{use_key => value}}`. For a transport
  or a ground station the five uses are always present.
  """
  @spec uses(String.t(), String.t(), tuple(), keyword()) :: %{term() => %{atom() => term()}}
  def uses(organization_id, mission_id, {kind, ids} = subject, opts \\ []) do
    merged =
      for participant <- all(),
          Modules.exports?(participant, :uses, 4),
          {id, uses} <- participant.uses(organization_id, mission_id, subject, opts),
          reduce: %{} do
        acc -> Map.update(acc, id, uses, &Map.merge(&1, uses))
      end

    if kind in [:transport, :ground_station],
      do: Map.new(ids, &{&1, Map.merge(@transport_uses, Map.get(merged, &1, %{}))}),
      else: merged
  end
end
