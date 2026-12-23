defmodule Cadence.Boundary.ContentBasis do
  @moduledoc """
  Canonical, versioned bytes for identities that are stored and later recomputed.

  The hashed bytes are `name:vN:` followed by compact JSON. Object keys are UTF-8
  strings sorted by their bytes. Values are nil, booleans, integers, UTF-8 strings,
  lists, and objects; atoms other than booleans and nil have a distinct tagged form.
  Floats have a distinct `$cadence_float` tag with the shortest decimal representation;
  negative zero is encoded as positive zero. Other Erlang terms have no implicit encoding.
  Call `raw_bytes/1` to explicitly
  tag a non-text binary as base64. User object keys beginning with `$` gain a
  second `$`, so they cannot collide with the unescaped scalar tags.
  """

  @name ~r/\A[a-z][a-z0-9_]*\z/
  # Maps and lists this small are encoded again rather than remembered: remembering one costs a hash
  # of the whole term and a store, more than encoding it again (measured, QA-14501: 25 percent less
  # time to hash a 3,000-rule set at 12 than at 3).
  @memo_min 12

  @spec digest(binary(), pos_integer(), keyword()) :: binary()
  def digest(name, version, fields) do
    prefix = prefix!(name, version)

    hash =
      name
      |> encoded(version, fields)
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16(case: :lower)

    prefix <> hash
  end

  @doc "The exact bytes fed to SHA-256; pin these as well as the digest in a golden test."
  @spec encoded(binary(), pos_integer(), keyword()) :: binary()
  def encoded(name, version, fields) do
    prefix = prefix!(name, version)

    unless Keyword.keyword?(fields) do
      raise ArgumentError, "content basis fields must be a keyword list of named values"
    end

    prefix <> encode_object(fields)
  end

  defmodule Fragment do
    @moduledoc "The canonical bytes of one term, encoded once (`ContentBasis.fragment/1`)."
    @enforce_keys [:bytes]
    defstruct [:bytes]
    @type t :: %__MODULE__{bytes: binary()}
  end

  @doc """
  The bytes `term` has inside a basis, encoded now and placed unchanged wherever the returned
  fragment appears in a later `digest/3` or `encoded/3`. A term that repeats (one packet definition
  in thousands of instances) is found again by a cheap key and costs one encoding, the digest is
  the same as when the term is inlined each time.
  """
  @spec fragment(term()) :: Fragment.t()
  def fragment(term) do
    {bytes, _memo} = encode(term, %{})
    %Fragment{bytes: bytes}
  end

  @doc "Explicitly encode a non-UTF-8 binary without confusing it with text."
  @spec raw_bytes(binary()) :: map()
  def raw_bytes(bytes) when is_binary(bytes), do: %{:"$cadence_bytes" => bytes}

  @doc "Select named fields from a struct explicitly; nested structs still need projection."
  @spec project(struct(), [atom()]) :: map()
  def project(%_{} = value, fields) when is_list(fields) do
    available = Map.from_struct(value)

    if Enum.any?(fields, &(not is_atom(&1) or not Map.has_key?(available, &1))) or
         length(Enum.uniq(fields)) != length(fields) do
      raise ArgumentError, "content basis projection has missing or duplicate fields"
    end

    Map.take(available, fields)
  end

  defp prefix!(name, version)
       when is_binary(name) and is_integer(version) and version > 0 do
    if Regex.match?(@name, name) do
      "#{name}:v#{version}:"
    else
      raise ArgumentError, "content basis name must be a lower-case identifier"
    end
  end

  defp prefix!(_name, _version),
    do: raise(ArgumentError, "content basis requires a name and positive integer version")

  # The encoder threads a memo of the bytes of every map and list it has already encoded, keyed by
  # the term itself: a binding set repeats one packet definition across thousands of instances, and
  # equal terms encode to equal bytes, so each distinct one is encoded once and the cost follows the
  # distinct content, not the repeats. The bytes are the ones the unmemoized walk produced.
  defp encode_object(entries) do
    {bytes, _memo} = encode_object(entries, %{})
    bytes
  end

  defp encode_object(entries, memo) do
    fields =
      Enum.map(entries, fn {key, value} ->
        key = object_key!(key)

        {key, value}
      end)
      |> Enum.sort_by(&elem(&1, 0))

    if has_duplicate_key?(fields) do
      raise ArgumentError, "duplicate content basis object key"
    end

    {inner, memo} =
      Enum.map_reduce(fields, memo, fn {key, value}, memo ->
        {encoded, memo} = encode(value, memo)
        {[Jason.encode!(escape_key(key)), ":", encoded], memo}
      end)

    {IO.iodata_to_binary(["{", Enum.intersperse(inner, ","), "}"]), memo}
  end

  # The fields are sorted by key, so a duplicate is adjacent.
  defp has_duplicate_key?(fields) do
    fields
    |> Enum.map(&elem(&1, 0))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.any?(fn [a, b] -> a == b end)
  end

  defp object_key!(key) when is_atom(key), do: key |> Atom.to_string() |> object_key!()

  defp object_key!(key) when is_binary(key) do
    if String.valid?(key), do: key, else: raise(ArgumentError, "content basis key must be UTF-8")
  end

  defp object_key!(_key), do: raise(ArgumentError, "content basis object keys must be text")

  defp escape_key("$" <> _rest = key), do: "$" <> key
  defp escape_key(key), do: key

  defp encode(%Fragment{bytes: bytes}, memo), do: {bytes, memo}
  defp encode(nil, memo), do: {"null", memo}
  defp encode(true, memo), do: {"true", memo}
  defp encode(false, memo), do: {"false", memo}
  defp encode(value, memo) when is_integer(value), do: {Integer.to_string(value), memo}

  defp encode(value, memo) when is_float(value) do
    value = if value == 0.0, do: 0.0, else: value

    {"{\"$cadence_float\":" <> Jason.encode!(:erlang.float_to_binary(value, [:short])) <> "}",
     memo}
  end

  defp encode(value, memo) when is_binary(value) do
    if String.valid?(value),
      do: {Jason.encode!(value), memo},
      else: raise(ArgumentError, "content basis binary must be UTF-8; use raw_bytes/1")
  end

  defp encode(value, memo) when is_atom(value) do
    {text, memo} = encode(Atom.to_string(value), memo)
    {"{\"$cadence_atom\":" <> text <> "}", memo}
  end

  defp encode(value, memo) when is_list(value) and length(value) < @memo_min,
    do: encode_list(value, memo)

  defp encode(value, memo) when is_list(value), do: memoized(value, memo, &encode_list/2)

  defp encode(%{:"$cadence_bytes" => bytes} = value, memo)
       when map_size(value) == 1 and is_binary(bytes),
       do:
         {"{\"$cadence_bytes\":" <> Jason.encode!(Base.encode64(bytes, padding: false)) <> "}",
          memo}

  defp encode(%{} = value, memo) when not is_struct(value) and map_size(value) < @memo_min,
    do: encode_object(Map.to_list(value), memo)

  defp encode(%{} = value, memo) when not is_struct(value),
    do: memoized(value, memo, &encode_object(Map.to_list(&1), &2))

  defp encode(value, _memo),
    do: raise(ArgumentError, "unsupported content basis value: #{inspect(value)}")

  defp encode_list(value, memo) do
    {parts, memo} = Enum.map_reduce(value, memo, &encode/2)
    {IO.iodata_to_binary(["[", Enum.intersperse(parts, ","), "]"]), memo}
  end

  defp memoized(value, memo, encoder) do
    case memo do
      %{^value => bytes} ->
        {bytes, memo}

      _ ->
        {bytes, memo} = encoder.(value, memo)
        {bytes, Map.put(memo, value, bytes)}
    end
  end
end
