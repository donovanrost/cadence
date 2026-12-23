defmodule Cadence.GroundNetwork.Providers.Contracts.ProviderError do
  @moduledoc """
  Structured provider failure classification used by every adapter.

  It carries two separate facts (#1289):

  - `category` is what went wrong, for health, Attention and the operator's words
    (`provider_unavailable`: the provider couldn't be reached or couldn't serve the request).
  - `outcome` is whether the request may have taken effect, for every caller that mutates:
    `:not_sent` (it never reached the provider, so nothing happened), `:refused` (the provider
    answered that it didn't do it) or `:unknown` (it may have: a timeout, a dropped connection,
    an unreadable answer, or any 5xx, which a gateway can send after the provider committed).
    An unknown outcome is never resent as if nothing happened; the caller settles it against
    the provider (by client reference, or with an operator's evidence). A struct built without
    an outcome reads `:unknown`.
  """

  alias Cadence.Platform.RedactedJson

  @categories %{
    "invalid_request" => :invalid_request,
    "authentication_failed" => :authentication_failed,
    "authorization_failed" => :authorization_failed,
    "unsupported_capability" => :unsupported_capability,
    "not_found" => :not_found,
    "conflict" => :conflict,
    "no_capacity" => :no_capacity,
    "orbit_not_ready" => :provider_not_ready,
    "rate_limited" => :rate_limited,
    "provider_unavailable" => :provider_unavailable,
    "known_timeout" => :known_timeout,
    "ambiguous_outcome" => :ambiguous_outcome,
    "malformed_response" => :malformed_response
  }

  @type category :: atom()
  @type outcome :: :not_sent | :refused | :unknown
  @type t :: %__MODULE__{
          category: category(),
          detail: binary(),
          retryable: boolean(),
          retry_after_seconds: non_neg_integer() | nil,
          provider_request_ref: binary() | nil,
          http_status: non_neg_integer() | nil,
          outcome: outcome(),
          evidence: map()
        }

  defstruct [
    :category,
    :detail,
    :retry_after_seconds,
    :provider_request_ref,
    :http_status,
    retryable: false,
    outcome: :unknown,
    evidence: %{}
  ]

  @spec from_response(non_neg_integer(), term()) :: t()
  def from_response(status, body) do
    evidence = sanitize(body)
    error = if is_map(body), do: Map.get(body, "error", %{}), else: %{}
    category = Map.get(@categories, error["code"], fallback_category(status))
    outcome = response_outcome(status, category)

    %__MODULE__{
      category: category,
      detail: error["detail"] || "provider request failed with HTTP #{status}",
      # Resending is the default only when the provider said it did nothing (a 429). A 5xx's
      # outcome is unknown: it is settled first, never resent blind.
      retryable: Map.get(error, "retryable", status == 429),
      retry_after_seconds: error["retry_after_seconds"],
      provider_request_ref: error["provider_request_ref"],
      http_status: status,
      outcome: outcome,
      evidence: evidence
    }
  end

  @doc "The request never reached the provider (refused or unreachable before sending)."
  @spec unavailable(term()) :: t()
  def unavailable(reason) do
    %__MODULE__{
      category: :provider_unavailable,
      detail: "provider request was not sent",
      retryable: true,
      outcome: :not_sent,
      evidence: sanitize(reason)
    }
  end

  @spec ambiguous(term()) :: t()
  def ambiguous(reason) do
    %__MODULE__{
      category: :ambiguous_outcome,
      detail: "provider request outcome is unknown",
      retryable: false,
      outcome: :unknown,
      evidence: sanitize(reason)
    }
  end

  @doc "The provider answered, but not in the declared contract: whatever it did is unknown."
  @spec malformed(term()) :: t()
  def malformed(reason) do
    %__MODULE__{
      category: :malformed_response,
      detail: "provider response did not match the declared contract",
      retryable: false,
      outcome: :unknown,
      evidence: sanitize(reason)
    }
  end

  @doc "A request Cadence refused to send (a bad context, credential or address): never sent."
  @spec invalid(binary(), term()) :: t()
  def invalid(detail, evidence \\ %{}) do
    %__MODULE__{
      category: :invalid_request,
      detail: detail,
      retryable: false,
      outcome: :not_sent,
      evidence: sanitize(evidence)
    }
  end

  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = error) do
    %{
      "category" => Atom.to_string(error.category),
      "detail" => error.detail,
      "retryable" => error.retryable,
      "retry_after_seconds" => error.retry_after_seconds,
      "provider_request_ref" => error.provider_request_ref,
      "http_status" => error.http_status,
      "outcome" => Atom.to_string(error.outcome),
      "evidence" => error.evidence
    }
  end

  # Only a 4xx is the provider's own answer that it didn't act, unless it says the outcome is
  # ambiguous. A 5xx can come from a gateway after the provider committed, and anything else (a
  # 2xx without data, a 3xx that isn't followed) doesn't say.
  defp response_outcome(_status, :ambiguous_outcome), do: :unknown
  defp response_outcome(status, _category) when status >= 400 and status < 500, do: :refused
  defp response_outcome(_status, _category), do: :unknown

  defp fallback_category(401), do: :authentication_failed
  defp fallback_category(403), do: :authorization_failed
  defp fallback_category(404), do: :not_found
  defp fallback_category(409), do: :conflict
  defp fallback_category(422), do: :invalid_request
  defp fallback_category(429), do: :rate_limited
  defp fallback_category(status) when status >= 500, do: :provider_unavailable
  defp fallback_category(_status), do: :provider_error

  defp sanitize(value), do: RedactedJson.sanitize(value)
end
