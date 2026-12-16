defmodule Cadence.MissionRuntime.Engine.PartitionOwner.ScidRoutesCache do
  @moduledoc """
  A partition's `Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes`: what its source endpoint may accept by
  frame SCID. A craft's SCID is edited through the spacecraft API with no activation, and a relay's
  set through a reviewed change, so the routes are not in the runtime spec. Control pushes them
  (`Missions.update_scid_routes/2`, a `ScidRoutesBasis`) and the partition only holds them:

    * at start and at each activation it reads the basis the mission holds (`MissionAdmission`), a
      local call, so a partition never waits on control;
    * a newer basis pushed while it runs replaces them (`apply_basis/2`);
    * a refused batch is the sign a stale SCID shows: `take_refusal/1` says, at most every
      `retry_ms` (5 s, so a genuinely foreign frame stream doesn't make control read on every
      batch), that the partition should publish a `ScidRefused` observation, and control pushes a
      newer basis.

  An endpoint no basis names checks nothing: a doubt refuses no frame.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.MissionAdmission
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis

  @retry_ms 5_000

  @type t :: %{
          routes: ScidRoutes.t(),
          basis_sha256: binary() | nil,
          refused?: boolean(),
          notified_at: integer() | nil
        }

  @doc """
  The routes of the partition's source endpoint as the mission holds them now. `source` is the
  mission's `MissionAdmission`, or the `ScidRoutesBasis` itself for a replay session, which has no
  admission (`nil` or unreachable: routes that check nothing).
  """
  @spec build(map(), PartitionKey.t(), GenServer.server() | ScidRoutesBasis.t() | nil) :: t()
  def build(_activation, %PartitionKey{affinity: :source_endpoint, value: endpoint}, source)
      when is_binary(endpoint),
      do: new(held_routes(source, endpoint), nil)

  def build(_activation, _partition_key, _admission), do: new(ScidRoutes.none(), nil)

  defp held_routes(nil, _endpoint), do: ScidRoutes.none()

  defp held_routes(%ScidRoutesBasis{} = basis, endpoint),
    do: ScidRoutesBasis.fetch(basis, endpoint)

  defp held_routes(admission, endpoint) do
    MissionAdmission.scid_routes(admission, endpoint)
  catch
    # An admission that can't answer restricts nothing; losing it retires the partition anyway.
    :exit, _unavailable -> ScidRoutes.none()
  end

  defp new(routes, basis_sha256),
    do: %{routes: routes, basis_sha256: basis_sha256, refused?: false, notified_at: nil}

  @doc "The routes to decode with."
  @spec routes(t()) :: ScidRoutes.t()
  def routes(%{routes: routes}), do: routes

  @doc "Takes a pushed basis: its routes for this partition's endpoint, and refusals forgotten."
  @spec apply_basis(t(), ScidRoutesBasis.t(), PartitionKey.t()) :: t()
  def apply_basis(cache, %ScidRoutesBasis{} = basis, %PartitionKey{value: endpoint}),
    do: %{
      cache
      | routes: ScidRoutesBasis.fetch(basis, endpoint),
        basis_sha256: basis.content_sha256,
        refused?: false
    }

  @doc "Notes that a decode refused frames, so control is told (`take_refusal/1`)."
  @spec note_refusals(t(), map()) :: t()
  def note_refusals(cache, %{scid_check: %{refused: refused}}) when map_size(refused) > 0,
    do: %{cache | refused?: true}

  def note_refusals(cache, _decode_result), do: cache

  @doc """
  Whether a refusal should be told to control now: `{:notify, cache}` at most every `retry_ms`
  while frames keep being refused, `{:none, cache}` otherwise.
  """
  @spec take_refusal(t()) :: {:notify | :none, t()}
  def take_refusal(%{refused?: true, notified_at: notified_at} = cache) do
    now = System.monotonic_time(:millisecond)

    if is_nil(notified_at) or now - notified_at >= retry_ms(),
      do: {:notify, %{cache | notified_at: now, refused?: false}},
      else: {:none, cache}
  end

  def take_refusal(cache), do: {:none, cache}

  defp retry_ms, do: @retry_ms
end
