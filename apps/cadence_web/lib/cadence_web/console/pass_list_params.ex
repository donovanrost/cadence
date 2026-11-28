defmodule CadenceWeb.Console.PassListParams do
  @moduledoc """
  `GET …/passes` query params beyond the window (docs/apogee/api/contacts.md): `states` (a comma
  list of reservation words, plus a hand-started contact's own `defined`/`stopped`), `station`,
  `order` (`asc`, the default, or `desc` by start), `include=hand_started` (U78),
  and `view=history` with an optional `history_states` comma list (#907).
  """

  alias Cadence.Contacts.PassWindows
  alias Cadence.Reads.HandStartedPasses

  @booked ~w(requesting pending confirmed active completed unknown rejected canceling canceled failed abandoned_by_archive)
  @states Enum.uniq(@booked ++ HandStartedPasses.states())
  @history_states PassWindows.history_states()
  @default_span_s 86_400

  @doc "Passes look forward: by default `from` is now and `to` is a day later."
  @spec with_defaults(map()) :: map()
  def with_defaults(params) do
    now = DateTime.utc_now() |> DateTime.truncate(:millisecond)

    from =
      case DateTime.from_iso8601(params["from"] || "") do
        {:ok, from, _offset} -> from
        _missing -> now
      end

    params
    |> Map.put_new_lazy("from", fn -> DateTime.to_iso8601(now) end)
    |> Map.put_new_lazy("to", fn -> DateTime.to_iso8601(DateTime.add(from, @default_span_s)) end)
  end

  @doc "The read's filters besides the window and spacecraft."
  @spec parse(map()) :: {:ok, map()} | {:error, {:invalid_params, map()}}
  def parse(params) do
    with {:ok, history?} <- history(params["view"]),
         {:ok, states} <- state_list(params["states"], "states", @states),
         {:ok, history_states} <- history_states(params["history_states"], history?),
         {:ok, order} <- order(params["order"], history?),
         {:ok, hand_started?} <- include(params["include"]) do
      {:ok,
       %{
         station: blank_to_nil(params["station"]),
         states: states,
         history: history?,
         history_states: history_states,
         order: order,
         hand_started: hand_started?
       }}
    end
  end

  defp history(nil), do: {:ok, false}
  defp history("history"), do: {:ok, true}
  defp history(_value), do: invalid("view", "must be history")

  defp history_states(value, true), do: state_list(value, "history_states", @history_states)
  defp history_states(nil, false), do: {:ok, nil}
  defp history_states(_value, false), do: invalid("history_states", "requires view=history")

  defp state_list(value, _key, _allowed) when value in [nil, ""], do: {:ok, nil}

  defp state_list(value, key, allowed) when is_binary(value) do
    states = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    if Enum.all?(states, &(&1 in allowed)),
      do: {:ok, states},
      else: invalid(key, "must be a comma list of #{Enum.join(allowed, ", ")}")
  end

  defp state_list(_value, key, _allowed), do: invalid(key, "must be a comma list")

  defp order(value, true) when value in [nil, "desc"], do: {:ok, :desc}
  defp order(_value, true), do: invalid("order", "must be desc for view=history")
  defp order(value, false) when value in [nil, "asc"], do: {:ok, :asc}
  defp order("desc", false), do: {:ok, :desc}
  defp order(_value, false), do: invalid("order", "must be asc or desc")

  defp include(nil), do: {:ok, false}
  defp include(""), do: {:ok, false}
  defp include("hand_started"), do: {:ok, true}
  defp include(_value), do: invalid("include", "must be hand_started")

  defp invalid(key, message), do: {:error, {:invalid_params, %{key => message}}}

  defp blank_to_nil(value) when is_binary(value) and value != "", do: value
  defp blank_to_nil(_value), do: nil
end
