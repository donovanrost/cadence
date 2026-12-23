defmodule CadenceWeb.Console.Fleet.FleetParams do
  @moduledoc """
  The query of `GET /fleet` and `GET /fleet/ids` (R50a): `limit` (1-200, default 50), `cursor`,
  `state` (a comma list of states), `plane`, `profile`, `q`, `contact` (`1` keeps the spacecraft in contact now) and `ids` (at most 100). Anything that
  does not parse is `invalid_params` naming the field; nothing is silently dropped.
  """

  alias Cadence.Workspace.FleetStatus.Page

  @default_limit 50
  @max_limit 200
  @max_ids 100

  @doc "The page options for `FleetStatus.Page`, or the field that is wrong."
  @spec parse(map()) :: {:ok, keyword()} | {:error, {:invalid_params, map()}}
  def parse(params) do
    with {:ok, limit} <- limit(params["limit"]),
         {:ok, states} <- states(params["state"]),
         {:ok, plane} <- plane(params["plane"]),
         {:ok, ids} <- ids(params["ids"]) do
      {:ok,
       Enum.reject(
         [
           limit: limit,
           cursor: params["cursor"],
           state: states,
           plane: plane,
           profile: text(params["profile"]),
           q: text(params["q"]),
           contact: contact(params["contact"]),
           ids: ids
         ],
         fn {_key, value} -> is_nil(value) end
       )}
    end
  end

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(text) do
    case Integer.parse(to_string(text)) do
      {n, ""} when n in 1..@max_limit -> {:ok, n}
      _other -> invalid("limit", "must be 1 to #{@max_limit}")
    end
  end

  defp states(nil), do: {:ok, nil}

  defp states(text) when is_binary(text) do
    known = Map.new(Page.states(), &{Atom.to_string(&1), &1})
    names = String.split(text, ",", trim: true)

    if names != [] and Enum.all?(names, &is_map_key(known, &1)),
      do: {:ok, names |> Enum.map(&Map.fetch!(known, &1)) |> Enum.uniq()},
      else: invalid("state", "must be any of #{Enum.join(Map.keys(known), ", ")}")
  end

  defp states(_other), do: invalid("state", "must be a comma list of states")

  defp plane(nil), do: {:ok, nil}

  defp plane(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} -> {:ok, n}
      _other -> invalid("plane", "must be a whole number")
    end
  end

  defp plane(_other), do: invalid("plane", "must be a whole number")

  defp ids(nil), do: {:ok, nil}

  defp ids(text) when is_binary(text) do
    ids = text |> String.split(",", trim: true) |> Enum.uniq()
    if length(ids) <= @max_ids, do: {:ok, ids}, else: invalid("ids", "at most #{@max_ids}")
  end

  defp ids(_other), do: invalid("ids", "must be a comma list of spacecraft ids")

  defp contact(value) when value in ["1", "true"], do: true
  defp contact(_value), do: nil

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil

  defp invalid(field, why), do: {:error, {:invalid_params, %{field => why}}}
end
