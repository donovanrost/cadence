defmodule Cadence.Fleet.Spacecraft.ConfigKinds.NameHolds do
  @moduledoc """
  The same-name HOLD (`spacecraft_name_exists`, acknowledge; QA-5004, DEC-T5-5): a spacecraft
  create, or an update that renames, whose name another spacecraft of the mission already has. A
  name is a warning, never a refusal: names are not unique in the product (the SCID is, and its
  clash is an error from the validation check).

  The comparison is against the mission as it will be after the set: live and archived spacecraft,
  with each create and update of the set replaced by its proposed document. Names match ignoring
  case and surrounding space. One read covers every name of the set. Only a spacecraft of the set
  gets an item, naming one other (live ones first, then ones of the set) by Name and SCID;
  `details.also` counts the rest.
  """

  alias Cadence.Fleet.Spacecraft.SpacecraftStore

  @reason :spacecraft_name_exists

  @spec reason() :: atom()
  def reason, do: @reason

  @spec holds(binary(), binary(), [map()]) :: [map()]
  def holds(organization_id, mission_id, entries) do
    proposed = proposed(entries)

    case Enum.filter(proposed, & &1.check?) do
      [] ->
        []

      checked ->
        in_set = MapSet.new(proposed, & &1.id)

        live =
          organization_id
          |> SpacecraftStore.named(mission_id, checked |> Enum.map(& &1.key) |> Enum.uniq())
          |> Enum.reject(&MapSet.member?(in_set, &1.id))
          |> Enum.group_by(&key(&1.name))

        by_key = Enum.group_by(proposed, & &1.key)

        for craft <- checked,
            others = others(craft, live, by_key),
            others != [],
            do: item(craft, others)
    end
  end

  # Created and updated spacecraft with a name; `check?`: a create, or an update that renames.
  defp proposed(entries) do
    for %{kind: "spacecraft", op: op, entity_id: id} = entry <- entries,
        op in [:create, :update],
        name = name(Map.get(entry, :proposed)),
        name != "" do
      %{
        id: id,
        name: name,
        key: key(name),
        scid: scid(Map.get(entry, :proposed)),
        check?: op == :create or key(name) != key(name(Map.get(entry, :previous)) || "")
      }
    end
  end

  defp others(craft, live, by_key) do
    mine = Map.get(live, craft.key, [])

    theirs =
      by_key
      |> Map.get(craft.key, [])
      |> Enum.reject(&(&1.id == craft.id))
      |> Enum.sort_by(&{&1.scid || -1, &1.id})
      |> Enum.map(&%{id: &1.id, name: &1.name, scid: &1.scid, archived?: false, in_set?: true})

    Enum.map(mine, &Map.put(&1, :in_set?, false)) ++ theirs
  end

  defp item(craft, [other | rest]) do
    %{
      op_id: nil,
      change_id: nil,
      kind: "spacecraft",
      entity_id: craft.id,
      reason: @reason,
      blocking: false,
      sentence: sentence(other),
      details: %{
        name: craft.name,
        existing: %{
          id: other.id,
          name: other.name,
          scid: other.scid,
          archived: other.archived?,
          in_set: other.in_set?
        },
        also: length(rest)
      }
    }
  end

  @doc "DEC-R70-1: the words, naming the other craft by Name and SCID."
  @spec sentence(map()) :: String.t()
  def sentence(%{name: name, scid: scid, archived?: archived?, in_set?: in_set?}) do
    where = if in_set?, do: "this change set", else: "this mission"
    scid = if is_integer(scid), do: "SCID #{scid}", else: "no SCID"
    archived = if archived?, do: " (archived)", else: ""
    "Another spacecraft in #{where} is named #{String.trim(name)} (#{scid})#{archived}."
  end

  defp name(%{"display_name" => name}) when is_binary(name), do: String.trim(name)
  defp name(_document), do: nil

  defp scid(%{"scid" => scid}) when is_integer(scid), do: scid
  defp scid(_document), do: nil

  defp key(name), do: name |> String.trim() |> String.downcase()
end
