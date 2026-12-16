defmodule Cadence.MissionRuntime.ProtocolAnomalies.Names do
  @moduledoc """
  The names a protocol-anomaly read puts beside its ids: name + SCID for a spacecraft, label for a
  source endpoint, from the fleet directory's views (ADR-026 section 4: the one read another area
  makes of Fleet's tables, in its own statement, with no dependency on Fleet), archived craft
  included. Loaded once per read for exactly the ids the read shows: at most two statements however
  many rows. An id with no match is still returned, with `name`/`label` and `scid` `nil`: the console
  never shows an id in a name's place (ux U25), it drops that part.
  """

  import Ecto.Query

  alias Cadence.Platform.Repo

  @batch 500

  @type t :: %{spacecraft: map(), endpoints: map()}

  @doc "The names of the given spacecraft and source endpoint ids (nils and repeats are fine)."
  @spec load(binary(), binary(), [binary() | nil], [binary() | nil]) :: t()
  def load(organization_id, mission_id, spacecraft_ids, endpoint_ids) do
    %{
      spacecraft: spacecraft(organization_id, mission_id, ids(spacecraft_ids)),
      endpoints: endpoints(organization_id, mission_id, ids(endpoint_ids))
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

  defp spacecraft(_organization_id, _mission_id, []), do: %{}

  defp spacecraft(organization_id, mission_id, ids) do
    ids
    |> Enum.chunk_every(@batch)
    |> Enum.flat_map(fn chunk ->
      from(row in "fleet_spacecraft_directory",
        prefix: "management",
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.spacecraft_id in ^chunk,
        select: %{id: row.spacecraft_id, display_name: row.display_name, scid: row.scid}
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.id, &1})
  end

  defp endpoints(_organization_id, _mission_id, []), do: %{}

  defp endpoints(organization_id, mission_id, ids) do
    ids
    |> Enum.chunk_every(@batch)
    |> Enum.flat_map(fn chunk ->
      from(row in "fleet_source_endpoint_directory",
        prefix: "management",
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.id in ^chunk,
        select: %{id: row.id, display_name: row.display_name}
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.id, &1})
  end

  defp ids(ids), do: ids |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil
end
