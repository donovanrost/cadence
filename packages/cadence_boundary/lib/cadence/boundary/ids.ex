defmodule Cadence.Boundary.Ids do
  @moduledoc "Stable identifiers and safe route-segment validation."

  @clock_key {__MODULE__, :clock}
  # Microseconds since the epoch fit in 11 base-32 digits until the year 3100.
  @time_digits 11
  @random_bits 80
  @random_digits 16
  @max_identifier_bytes 120
  @identifier_pattern ~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]*\z/
  @managed_source_endpoint_prefix "spacecraft_runtime:"

  @doc "Builds the persisted ID for a spacecraft's managed source endpoint."
  @spec managed_source_endpoint_id(binary()) :: binary()
  def managed_source_endpoint_id(spacecraft_id),
    do: @managed_source_endpoint_prefix <> spacecraft_id

  @doc "Returns the spacecraft ID encoded in a managed source endpoint ID."
  @spec spacecraft_id_from_managed_source_endpoint(term()) :: binary() | nil
  def spacecraft_id_from_managed_source_endpoint(
        @managed_source_endpoint_prefix <> spacecraft_id
      ),
      do: spacecraft_id

  def spacecraft_id_from_managed_source_endpoint(_endpoint_id), do: nil

  @doc """
  A new identifier: the prefix, then the creation time and 80 random bits, in lowercase base 32.

  Ids sort by creation on one node: the time is the wall clock in microseconds, held strictly
  increasing, and is a fixed-width prefix of the rest. They carry nothing else. There is no node or
  boot id and no sequence (#1296): an id a tenant sees can't be guessed from another one, and two
  ids tell nothing about how many ids the node made between them, for any tenant.
  """
  @spec new(binary()) :: binary()
  def new(prefix) when is_binary(prefix) do
    prefix <> "_" <> digits(next_microsecond(), @time_digits) <> random_digits()
  end

  @doc """
  An identifier that carries nothing but its prefix: 128 random bits, with no time and no order.
  Use it where even the creation time shouldn't show, or where ids are never sorted.
  """
  @spec opaque(binary()) :: binary()
  def opaque(prefix) when is_binary(prefix) do
    random = 16 |> :crypto.strong_rand_bytes() |> Base.encode32(case: :lower, padding: false)
    prefix <> "_" <> random
  end

  @doc "Returns whether a persisted identifier is safe to use as one route segment."
  @spec valid_identifier?(term()) :: boolean()
  def valid_identifier?(value)
      when is_binary(value) and byte_size(value) <= @max_identifier_bytes and
             value not in [".", ".."] do
    String.valid?(value) and Regex.match?(@identifier_pattern, value)
  end

  def valid_identifier?(_value), do: false

  @doc "Validates an identifier without encoding or changing its persisted value."
  @spec path_segment(term()) :: {:ok, binary()} | {:error, :invalid_identifier}
  def path_segment(value) do
    if valid_identifier?(value), do: {:ok, value}, else: {:error, :invalid_identifier}
  end

  # The node's id clock: the last microsecond handed out, so every id is later than the one
  # before it even when the wall clock repeats or steps back. It counts time, not ids: it runs ahead
  # of the wall clock only past a million ids a second.
  defp next_microsecond do
    clock = clock()
    advance(clock, System.os_time(:microsecond))
  end

  defp advance(clock, now) do
    last = :atomics.get(clock, 1)
    next = max(now, last + 1)

    case :atomics.compare_exchange(clock, 1, last, next) do
      :ok -> next
      _changed -> advance(clock, System.os_time(:microsecond))
    end
  end

  defp clock do
    case :persistent_term.get(@clock_key, nil) do
      nil ->
        clock = :atomics.new(1, signed: true)
        :persistent_term.put(@clock_key, clock)
        clock

      clock ->
        clock
    end
  end

  defp random_digits do
    <<random::size(@random_bits)>> = :crypto.strong_rand_bytes(div(@random_bits, 8))
    digits(random, @random_digits)
  end

  # Base 32 with the digits 0-9 then a-v, whose byte order is their value order, so fixed-width
  # strings sort as their numbers do.
  defp digits(value, width) do
    value
    |> Integer.to_string(32)
    |> String.downcase()
    |> String.pad_leading(width, "0")
  end
end
