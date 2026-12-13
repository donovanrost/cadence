defmodule Cadence.Platform.Secrets.Backend do
  @moduledoc """
  Capability-based contract for ephemeral secret backends. Platform reads the backend and the
  material resolver the composition configures for data source credentials; it names neither.

  Inversion (DEC-SP-4): config :cadence_platform, :data_source_credentials
  """

  @type capability :: :resolve | :create | :rotate | :revoke
  @type descriptor :: struct() | map()
  @type response :: map() | binary()

  @callback capabilities(keyword()) :: [capability()]
  @callback resolve(descriptor(), keyword()) :: {:ok, response()} | {:error, term()}
  @callback create(descriptor(), keyword()) :: {:ok, response()} | {:error, term()}
  @callback rotate(descriptor(), keyword()) :: {:ok, response()} | {:error, term()}
  @callback revoke(descriptor(), keyword()) :: {:ok, response()} | {:error, term()}

  @optional_callbacks create: 2, rotate: 2, revoke: 2
end
