defmodule Cadence.Fleet.ActivationParticipants do
  @moduledoc """
  Registry and fan-out of the activation participants
  (`Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant`), configured with
  `config :cadence_fleet, :activation_participants, [Module, ...]`.

  The list order is the registration order. The change-set engine and the apply reach every area
  only through this module, so they have no compile-time dependency on the areas. The order of the
  composition is ground network, fleet, contacts, commanding, telemetry: it reproduces the order
  the kinds had in the one global list.
  """

  alias Cadence.Boundary.Modules
  alias Cadence.Fleet.ActivationParticipants.Contracts.FleetDelta
  alias Cadence.Fleet.Directory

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
    participants = Application.get_env(:cadence_fleet, :activation_participants, [])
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
    all()
    |> Enum.filter(&Modules.exports?(&1, :on_apply, 5))
    |> Enum.reduce_while({:ok, %{}}, fn participant, {:ok, outputs} ->
      result = participant.on_apply(stage, organization_id, mission_id, delta, ctx)
      collect(result, participant.key(), outputs)
    end)
  end

  defp collect(:ok, _key, outputs), do: {:cont, {:ok, outputs}}
  defp collect({:ok, output}, key, outputs), do: {:cont, {:ok, Map.put(outputs, key, output)}}
  defp collect({:error, reason}, _key, _outputs), do: {:halt, {:error, reason}}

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
  What the participants add to one spacecraft's configuration review, in registration order:
  `{:ok, [contribution]}` (empty when none takes part) or the first participant's `{:error, reason}`.
  """
  @spec review_contribution(String.t(), String.t(), map()) :: {:ok, [map()]} | {:error, term()}
  def review_contribution(organization_id, mission_id, review) do
    all()
    |> Enum.filter(&Modules.exports?(&1, :review_contribution, 3))
    |> Enum.reduce_while({:ok, []}, fn participant, {:ok, acc} ->
      case participant.review_contribution(organization_id, mission_id, review) do
        {:ok, contribution} -> {:cont, {:ok, [contribution | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, contributions} -> {:ok, Enum.reverse(contributions)}
      error -> error
    end
  end

  @listed 3

  @doc """
  The shape of a use with items: `%{count, items}`, `count` the full number and `items` at most
  three, only those `item` names (it returns nil for one whose line lacks the name it needs).
  """
  @spec listed([term()], (term() -> term())) :: %{count: non_neg_integer(), items: [term()]}
  def listed(uses, item) do
    %{
      count: length(uses),
      items: uses |> Enum.map(item) |> Enum.filter(& &1) |> Enum.take(@listed)
    }
  end

  @doc """
  `listed/2` for uses that name a spacecraft: the names are read only for the uses that are looked
  at, a few at a time, until three items are found (the count is the whole list's). `id_of` gives a
  use's spacecraft id (or nil), `item` the item from the use and the `%{id => name}` read so far
  (nil when its line lacks the name it needs).
  """
  @spec listed_named(
          [term()],
          {String.t(), String.t()},
          (term() -> String.t() | nil),
          (term(), %{optional(String.t()) => String.t()} -> term())
        ) :: %{count: non_neg_integer(), items: [term()]}
  def listed_named(uses, {organization_id, mission_id}, id_of, item) do
    items =
      uses
      |> Stream.chunk_every(@listed * 4)
      |> Stream.flat_map(fn chunk ->
        ids = chunk |> Enum.map(id_of) |> Enum.filter(&is_binary/1)
        names = names(organization_id, mission_id, ids)
        Enum.map(chunk, &item.(&1, names))
      end)
      |> Stream.filter(& &1)
      |> Enum.take(@listed)

    %{count: length(uses), items: items}
  end

  defp names(_organization_id, _mission_id, []), do: %{}

  defp names(organization_id, mission_id, ids) do
    {:ok, refs} = Directory.spacecraft_by_ids(organization_id, mission_id, ids)
    for {id, %{display_name: name}} <- refs, is_binary(name), into: %{}, do: {id, name}
  end

  @doc """
  What uses `subject`, merged over the participants: `%{id => %{use_key => value}}`. For a transport
  or a ground station the five uses are always present. Subjects: `{:transport | :ground_station |
  :spacecraft | :scid | :revision, [id]}`; options: `except:` (what the same stage deletes beside it, as
  `{kind, entity_id}`).

  Per subject the participants answer: a transport or station, `routes`, `profile_routes` and
  `transports` (ground network) and `booked_passes` and `listening_now` (contacts); a spacecraft,
  `reserved`, `booked_passes` and `earliest_pass_at` (contacts) and `commanded` and
  `waiting_requests` (commanding); a SCID, `shared` (ground network); a mission model revision
  (`{:revision, ids}`), `waiting_groups` (commanding: the armed groups still waiting for a
  contact on a craft that runs it; option `limit:`).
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
