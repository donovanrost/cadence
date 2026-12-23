defmodule CadenceWeb.Console.Contacts.PassListParams do
  @moduledoc """
  `GET …/passes` query params beyond the window (docs/apogee/api/contacts.md): `states` (a comma
  list of reservation words, plus a hand-started contact's own `defined`/`stopped`), `station`,
  `order` (`asc`, the default, or `desc` by start), `include=hand_started` (U78),
  `view=history` with an optional `history_states` comma list (#907), `attention=open` (only the
  passes with an open or acknowledged attention item, R84) and `ids` (a comma list of at most
  #{100} reservation ids). Neither combines with the other, with `include=hand_started` or with
  `view=history`.
  """

  import Cadence.Platform.Params, only: [blank_to_nil: 1]
  alias Cadence.Contacts.ContactViews.PassWindows
  alias Cadence.Contacts.HandStartedPasses

  @booked ~w(requesting pending confirmed active completed unknown rejected canceling canceled failed abandoned_by_archive)
  @states Enum.uniq(@booked ++ HandStartedPasses.states())
  @history_states PassWindows.history_states()
  @default_span_s 86_400
  @max_ids 100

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
         {:ok, hand_started?} <- include(params["include"]),
         {:ok, attention?} <- attention(params["attention"]),
         {:ok, ids} <- ids(params["ids"]),
         :ok <- keyed_alone(attention?, ids, hand_started?, history?) do
      {:ok,
       %{
         attention: attention?,
         ids: ids,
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

  defp attention(value) when value in [nil, ""], do: {:ok, false}
  defp attention("open"), do: {:ok, true}
  defp attention(_value), do: invalid("attention", "must be open")

  defp ids(value) when value in [nil, ""], do: {:ok, nil}

  defp ids(value) when is_binary(value) do
    ids = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.uniq()

    if ids != [] and length(ids) <= @max_ids,
      do: {:ok, ids},
      else: invalid("ids", "must be 1 to #{@max_ids} comma-separated reservation ids")
  end

  defp ids(_value), do: invalid("ids", "must be a comma list")

  # `attention` and `ids` each stand alone: neither combines with the other, hand-started rows
  # or the history view.
  defp keyed_alone(true, ids, _hand_started?, _history?) when ids != nil,
    do: invalid("ids", "cannot combine with attention")

  defp keyed_alone(attention?, ids, hand_started?, history?),
    do: keyed_with(attention? or ids != nil, hand_started?, history?)

  defp keyed_with(false, _hand_started?, _history?), do: :ok

  defp keyed_with(true, true, _history?),
    do: invalid("include", "cannot combine with attention or ids")

  defp keyed_with(true, false, true), do: invalid("view", "cannot combine with attention or ids")
  defp keyed_with(true, false, false), do: :ok

  defp invalid(key, message), do: {:error, {:invalid_params, %{key => message}}}
end
