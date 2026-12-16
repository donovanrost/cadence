defmodule Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes do
  @moduledoc """
  What a source endpoint's partition may accept by frame SCID (#1078 P5 slice E1b). Pure: control
  builds it and pushes it to the mission in a `ScidRoutesBasis` (`UpdateScidRoutes`); the partition
  holds it and never reads it per packet or per frame.

    * the endpoint's **own** craft SCID: its frames are `:direct`;
    * for a **relay** endpoint (`relay.origin_spacecraft_ids`, ground's #1146) each declared origin
      craft's SCID: its frames are `{:relayed, craft}`, resolved only inside that set (DECISIONS
      #115: SCID routing never happens mission-wide). An origin craft that was archived is
      skipped, not an error: its frames are `{:archived, craft}`;
    * any other SCID is a `:mismatch`.

  An endpoint whose craft has no SCID can't be checked, so nothing is refused on it (that is what
  runs today: the check existed only for contact paths that named the craft's SCID).
  """

  defstruct source_endpoint_id: nil,
            own_spacecraft_id: nil,
            own_scid: nil,
            routes: %{}

  @type route :: %{
          spacecraft_id: binary(),
          state: :active | :archived | :unroutable,
          endpoint_id: binary() | nil
        }
  @type t :: %__MODULE__{
          source_endpoint_id: binary() | nil,
          own_spacecraft_id: binary() | nil,
          own_scid: non_neg_integer() | nil,
          routes: %{non_neg_integer() => route()}
        }
  @type verdict ::
          :direct
          | {:relayed, binary()}
          | {:archived, binary()}
          | {:unroutable, binary()}
          | :mismatch

  @doc "Routes that check nothing (an endpoint with no craft or no SCID, or one that can't be read)."
  @spec none() :: t()
  def none, do: %__MODULE__{}

  @doc """
  The routes of an endpoint: its craft and that craft's SCID (`nil` when it has none), and the
  `{spacecraft_id, scid, state, endpoint_id}` of each declared origin craft (those without a SCID
  can't be routed to and are left out): `state` is `:active`, `:archived`, or `:unroutable` (the
  craft has no managed source endpoint in the active runtime to hand its packets to), and
  `endpoint_id` the managed endpoint of an active one.
  """
  @spec new(binary(), binary() | nil, non_neg_integer() | nil, [
          {binary(), non_neg_integer() | nil, :active | :archived | :unroutable, binary() | nil}
        ]) :: t()
  def new(source_endpoint_id, own_spacecraft_id, own_scid, origins) do
    own_scid = if is_integer(own_scid), do: own_scid

    routes =
      for {id, scid, state, endpoint} <- origins,
          is_integer(scid),
          id != own_spacecraft_id,
          scid != own_scid,
          into: %{},
          do: {scid, %{spacecraft_id: id, state: state, endpoint_id: endpoint}}

    %__MODULE__{
      source_endpoint_id: source_endpoint_id,
      own_spacecraft_id: own_spacecraft_id,
      own_scid: own_scid,
      routes: routes
    }
  end

  @doc "The source endpoint a relayed origin craft's packets are handed to (its managed one)."
  @spec endpoint_for(t(), binary()) :: binary() | nil
  def endpoint_for(%__MODULE__{routes: routes}, spacecraft_id) do
    Enum.find_value(routes, fn {_scid, route} ->
      if route.spacecraft_id == spacecraft_id, do: route.endpoint_id
    end)
  end

  @doc """
  The routes with every origin whose managed endpoint is not in `active` (the endpoints that are
  sources of the active runtime generation) made `:unroutable`: nothing can be handed to a
  partition the runtime doesn't have.
  """
  @spec restrict(t(), MapSet.t(binary())) :: t()
  def restrict(%__MODULE__{routes: routes} = scid_routes, %MapSet{} = active) do
    routes =
      Map.new(routes, fn
        {scid, %{state: :active, endpoint_id: endpoint} = route} ->
          if MapSet.member?(active, endpoint),
            do: {scid, route},
            else: {scid, %{route | state: :unroutable, endpoint_id: nil}}

        other ->
          other
      end)

    %{scid_routes | routes: routes}
  end

  @doc "The managed endpoints the routes hand packets to."
  @spec endpoints(t()) :: [binary()]
  def endpoints(%__MODULE__{routes: routes}),
    do: for({_scid, %{state: :active, endpoint_id: endpoint}} <- routes, do: endpoint)

  @doc "Whether the endpoint declares a relay set with a routable origin."
  @spec relay?(t()) :: boolean()
  def relay?(%__MODULE__{routes: routes}), do: map_size(routes) > 0

  @doc "Whether any frame can be refused on this endpoint."
  @spec checks?(t()) :: boolean()
  def checks?(%__MODULE__{own_scid: scid} = routes), do: is_integer(scid) or relay?(routes)

  @doc "What a frame with this SCID is on this endpoint."
  @spec classify(t(), non_neg_integer()) :: verdict()
  def classify(%__MODULE__{own_scid: scid}, scid) when is_integer(scid), do: :direct

  def classify(%__MODULE__{routes: routes} = index, scid) do
    case Map.fetch(routes, scid) do
      {:ok, %{spacecraft_id: id, state: :active}} -> {:relayed, id}
      {:ok, %{spacecraft_id: id, state: :archived}} -> {:archived, id}
      {:ok, %{spacecraft_id: id, state: :unroutable}} -> {:unroutable, id}
      :error -> if checks?(index), do: :mismatch, else: :direct
    end
  end
end
