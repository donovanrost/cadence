defmodule Cadence.Platform.SegmentArchive.Contracts.Identity do
  @moduledoc "How a named archive instance qualifies the backend name its rows are keyed by."

  @doc "The url-safe, unpadded encoding of an instance id."
  @spec encode_instance_id(binary()) :: binary()
  def encode_instance_id(instance_id) when is_binary(instance_id),
    do: Base.url_encode64(instance_id, padding: false)

  @doc "`base`, or `base:<encoded instance id>` for a named instance."
  @spec scoped_backend(binary(), binary() | nil) :: binary()
  def scoped_backend(base, nil) when is_binary(base), do: base
  def scoped_backend(base, instance_id), do: base <> ":" <> encode_instance_id(instance_id)
end
