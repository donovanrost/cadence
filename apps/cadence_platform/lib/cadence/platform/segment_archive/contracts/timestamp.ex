defmodule Cadence.Platform.SegmentArchive.Contracts.Timestamp do
  @moduledoc "The datetime encodings segment entries and index rows use."

  @spec encode(DateTime.t() | nil) :: binary() | nil
  def encode(nil), do: nil
  def encode(%DateTime{} = value), do: DateTime.to_iso8601(value)

  @doc "Decodes an ISO 8601 string; raises on a bad one (the archive wrote it, so it is corrupt)."
  @spec decode!(binary() | nil) :: DateTime.t() | nil
  def decode!(nil), do: nil

  def decode!(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> datetime
      {:error, reason} -> raise "invalid archive datetime #{inspect(value)}: #{inspect(reason)}"
    end
  end

  @doc "The instant in UTC with microsecond precision (what the index columns hold)."
  @spec microsecond(DateTime.t() | nil) :: DateTime.t() | nil
  def microsecond(nil), do: nil

  def microsecond(%DateTime{} = value) do
    utc = DateTime.shift_zone!(value, "Etc/UTC")
    {microsecond, _precision} = utc.microsecond
    %{utc | microsecond: {microsecond, 6}}
  end
end
