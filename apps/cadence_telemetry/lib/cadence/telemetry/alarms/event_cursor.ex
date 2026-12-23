defmodule Cadence.Telemetry.Alarms.EventCursor do
  @moduledoc """
  QA-13201: the keyset of an episode's event history, `{at, event_id}` in the events' own order
  (oldest first, ties by id). A page of older events is "everything before this key", so a page
  boundary stays put while newer events keep arriving. Opaque on the wire.
  """

  @type key :: {DateTime.t(), binary()}

  @spec encode(key() | nil) :: binary() | nil
  def encode(nil), do: nil

  def encode({%DateTime{} = at, id}) when is_binary(id),
    do: [DateTime.to_iso8601(at), id] |> Jason.encode!() |> Base.url_encode64(padding: false)

  @spec decode(binary() | nil) :: {:ok, key() | nil} | {:error, :invalid_cursor}
  def decode(nil), do: {:ok, nil}

  def decode(cursor) when is_binary(cursor) do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [iso, id]} when is_binary(iso) and is_binary(id) <- Jason.decode(json),
         {:ok, at, 0} <- DateTime.from_iso8601(iso) do
      {:ok, {at, id}}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  def decode(_cursor), do: {:error, :invalid_cursor}
end
