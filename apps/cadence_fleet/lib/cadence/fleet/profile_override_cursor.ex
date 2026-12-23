defmodule Cadence.Fleet.ProfileOverrideCursor do
  @moduledoc """
  The opaque cursor of a profile's overrides paged by spacecraft name, spacecraft id, then path:
  the last row's sort key, so an override added or reset between pages neither repeats nor skips
  one that stays.
  """

  @spec encode({binary(), binary(), binary()}) :: binary()
  def encode({name, id, path}) when is_binary(name) and is_binary(id) and is_binary(path),
    do: [name, id, path] |> Jason.encode!() |> Base.url_encode64(padding: false)

  @spec decode(term()) :: {:ok, {binary(), binary(), binary()} | nil} | {:error, :invalid_cursor}
  def decode(nil), do: {:ok, nil}

  def decode(cursor) when is_binary(cursor) and byte_size(cursor) <= 1_024 do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [name, id, path]}
         when is_binary(name) and is_binary(id) and is_binary(path) <- Jason.decode(json) do
      {:ok, {name, id, path}}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  def decode(_cursor), do: {:error, :invalid_cursor}
end
