defmodule Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis do
  @moduledoc """
  What control pushes data so each source endpoint's partition can check frame SCIDs: the
  `ScidRoutes` of every source endpoint the mission's active generation names, with the identity
  of the set.

  A craft's SCID is edited through the spacecraft API with no activation, so the routes are not
  part of the runtime spec: control re-pushes a newer basis after a generation is applied, on a
  clock and after a refusal (`ScidRefused`). Data keeps the newest one by `issued_at` (control's
  clock) and treats an equal `content_sha256` as no change. An endpoint the basis does not name
  checks nothing: a doubt refuses no frame.
  """

  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes

  @enforce_keys [:organization_id, :mission_id, :issued_at, :routes, :content_sha256]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          organization_id: binary(),
          mission_id: binary(),
          issued_at: DateTime.t(),
          routes: %{optional(binary()) => ScidRoutes.t()},
          content_sha256: binary()
        }

  @doc "The basis of `routes` (by source endpoint id), with its hash."
  @spec new(binary(), binary(), DateTime.t(), %{optional(binary()) => ScidRoutes.t()}) ::
          {:ok, t()} | {:error, :invalid_scid_routes_basis}
  def new(organization_id, mission_id, %DateTime{} = issued_at, routes)
      when is_binary(organization_id) and is_binary(mission_id) and is_map(routes) do
    if Enum.all?(routes, &match?({id, %ScidRoutes{}} when is_binary(id), &1)) do
      {:ok,
       %__MODULE__{
         organization_id: organization_id,
         mission_id: mission_id,
         issued_at: issued_at,
         routes: routes,
         content_sha256: hash(routes)
       }}
    else
      {:error, :invalid_scid_routes_basis}
    end
  end

  def new(_organization_id, _mission_id, _issued_at, _routes),
    do: {:error, :invalid_scid_routes_basis}

  @doc "The routes of a source endpoint; routes that check nothing when the basis does not name it."
  @spec fetch(t() | nil, binary()) :: ScidRoutes.t()
  def fetch(%__MODULE__{routes: routes}, endpoint) when is_binary(endpoint),
    do: Map.get(routes, endpoint, ScidRoutes.none())

  def fetch(_no_basis, _endpoint), do: ScidRoutes.none()

  @doc "How `candidate` stands against the basis held: `:newer` (it replaces it), `:unchanged` (same routes) or `:older`."
  @spec compare(t(), t() | nil) :: :newer | :unchanged | :older
  def compare(%__MODULE__{}, nil), do: :newer

  def compare(%__MODULE__{} = candidate, %__MODULE__{} = held) do
    cond do
      candidate.content_sha256 == held.content_sha256 -> :unchanged
      DateTime.compare(candidate.issued_at, held.issued_at) == :lt -> :older
      true -> :newer
    end
  end

  defp hash(routes) do
    routes
    |> Enum.sort()
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
