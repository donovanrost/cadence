defmodule Cadence.GroundNetwork.Comms.ListenClaims.Columns do
  @moduledoc """
  What a stored claim reads of a stored configuration (QA-MS3b03). A claim is the endpoint a
  configuration binds, its mode (`delivery_auth`) and whether it is a shared listener; the other
  keys of a stored configuration (framing, reconnect, TLS, ingress metadata, the allowlist) are
  not asked of a claim someone else holds, so the database sends these five keys and the claims
  of a run do not decode the rest. The proposed configuration of an op is whole: its allowlist is
  checked from the configuration itself, not from a claim.
  """

  @doc "The wrapped configuration column cut to the keys a claim reads, as an Ecto fragment."
  defmacro claim_configuration(column) do
    quote do
      fragment(
        """
        jsonb_build_object('value', jsonb_strip_nulls(jsonb_build_object(
          'mode', ?->'value'->'mode', 'port', ?->'value'->'port', 'host', ?->'value'->'host',
          'delivery_auth', ?->'value'->'delivery_auth', 'listener', ?->'value'->'listener')))
        """,
        unquote(column),
        unquote(column),
        unquote(column),
        unquote(column),
        unquote(column)
      )
    end
  end
end
