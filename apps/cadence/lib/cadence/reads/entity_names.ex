defmodule Cadence.Reads.EntityNames do
  @moduledoc """
  The names a read puts beside its ids (protocol anomalies, raw observations): name + SCID for a
  spacecraft, label for a source endpoint, loaded once per read: two statements however many rows. An id with no match is
  still returned, with `name`/`label` and `scid` `nil`: the console never shows an id in a name's
  place (ux U25), it drops that part.
  """

  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Reads.OperationalState

  @type t :: %{spacecraft: map(), endpoints: map()}

  @spec load(binary(), binary()) :: t()
  def load(organization_id, mission_id) do
    %{
      spacecraft:
        organization_id
        |> SpacecraftStore.list_spacecraft(mission_id, include_archived: true)
        |> Map.new(&{&1.spacecraft_id, &1}),
      endpoints:
        organization_id
        |> OperationalState.list_source_endpoints(mission_id)
        |> Map.new(&{&1.source_endpoint_id, &1})
    }
  end

  @spec spacecraft(t(), binary()) :: %{id: binary(), name: binary() | nil, scid: integer() | nil}
  def spacecraft(%{spacecraft: by_id}, id) do
    case Map.get(by_id, id) do
      nil -> %{id: id, name: nil, scid: nil}
      craft -> %{id: id, name: text(craft.display_name), scid: craft.scid}
    end
  end

  @spec endpoint(t(), binary()) :: %{id: binary(), label: binary() | nil}
  def endpoint(%{endpoints: by_id}, id) do
    case Map.get(by_id, id) do
      nil -> %{id: id, label: nil}
      endpoint -> %{id: id, label: text(endpoint.display_name)}
    end
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil
end
