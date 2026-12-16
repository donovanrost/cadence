defmodule Cadence.Contacts.Bookings.OpportunityCapability do
  @moduledoc """
  Core-owned, expiring capability for a provider opportunity reservation: a payload signed with
  the secret configured as `config :cadence_contacts, :opportunity_capability_secret` (at least 32
  bytes; production sets it from `CADENCE_OPPORTUNITY_CAPABILITY_SECRET`). A booking search signs
  the opportunity it offers and the reservation verifies it, so only an offered opportunity can be
  booked. It belongs to the booking side (`Cadence.Contacts.Bookings`).
  """

  @salt "cadence-contact-opportunity-v1"
  @signature_bytes 32
  @default_max_age 15 * 60
  @minimum_secret_bytes 32

  @doc "Signs `payload`. `issued_at:` (Unix seconds, default now) dates it, for tests of expiry."
  @spec sign(map(), keyword()) :: binary()
  def sign(payload, opts \\ []) when is_map(payload) do
    issued_at = Keyword.get_lazy(opts, :issued_at, fn -> System.system_time(:second) end)
    body = canonical_json!(Map.put(payload, "issued_at", issued_at))
    signature = authenticate(body, secret!())

    Base.url_encode64(body <> signature, padding: false)
  end

  @doc "Verifies a capability `token`; `max_age:` (seconds, default 15 minutes) bounds its age."
  @spec verify(binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def verify(token, opts \\ [])

  def verify(token, opts) when is_binary(token) do
    secret = secret!()

    with {:ok, encoded} <- Base.url_decode64(token, padding: false),
         true <- byte_size(encoded) > @signature_bytes,
         {body, signature} <- split_signature(encoded),
         true <- :crypto.hash_equals(signature, authenticate(body, secret)),
         {:ok, payload} <- Jason.decode(body),
         true <- is_map(payload),
         :ok <- valid_age(payload, Keyword.get(opts, :max_age, @default_max_age)) do
      {:ok, payload}
    else
      # A genuine token that's too old says so: the console offers a new search (L15, qa).
      {:error, :expired_opportunity_capability} = expired -> expired
      _invalid -> {:error, :invalid_opportunity_capability}
    end
  end

  def verify(_token, _opts), do: {:error, :invalid_opportunity_capability}

  defp secret! do
    case Application.get_env(:cadence_contacts, :opportunity_capability_secret) do
      secret when is_binary(secret) and byte_size(secret) >= @minimum_secret_bytes -> secret
      _missing_or_short -> raise "Cadence opportunity capability secret is not configured"
    end
  end

  defp split_signature(encoded) do
    :erlang.split_binary(encoded, byte_size(encoded) - @signature_bytes)
  end

  defp authenticate(body, secret) when byte_size(secret) >= @minimum_secret_bytes,
    do: :crypto.mac(:hmac, :sha256, secret, @salt <> body)

  defp valid_age(%{"issued_at" => issued_at}, max_age)
       when is_integer(issued_at) and is_integer(max_age) and max_age >= 0 do
    now = System.system_time(:second)

    if issued_at <= now and now - issued_at <= max_age do
      :ok
    else
      {:error, :expired_opportunity_capability}
    end
  end

  defp valid_age(_payload, _max_age), do: {:error, :invalid_opportunity_capability}

  defp canonical_json!(value) when is_map(value) do
    if Enum.all?(Map.keys(value), &is_binary/1) do
      entries =
        value
        |> Enum.sort_by(fn {key, _value} -> key end)
        |> Enum.map_join(",", fn {key, item} ->
          Jason.encode!(key) <> ":" <> canonical_json!(item)
        end)

      "{" <> entries <> "}"
    else
      raise ArgumentError, "opportunity capability payload keys must be binaries"
    end
  end

  defp canonical_json!(value) when is_list(value) do
    "[" <> Enum.map_join(value, ",", &canonical_json!/1) <> "]"
  end

  defp canonical_json!(value)
       when is_binary(value) or is_integer(value) or is_float(value) or is_boolean(value) or
              is_nil(value) do
    Jason.encode!(value)
  end

  defp canonical_json!(_value), do: raise(ArgumentError, "invalid opportunity capability payload")
end
