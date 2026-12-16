defmodule Cadence.Fleet.Applications.Contracts.InputSource do
  @moduledoc """
  An application's desired inputs for a spacecraft's configuration draft, registered in
  `config :cadence_fleet, :application_input_sources, [Module, ...]` and folded by
  `Cadence.Fleet.ApplicationInputs`.

  Inversion (DEC-SP-4): config :cadence_fleet, :application_input_sources
  """

  alias Cadence.Platform.Auth.Contracts.Scope

  @doc "The content basis of each spacecraft's inputs (`%{spacecraft_id => basis}`), in a fixed number of queries."
  @callback bases(map(), [binary()]) :: %{binary() => binary()}

  @doc "Persists the inputs a saved draft document asks for, returning the document it keeps."
  @callback persist(Scope.t(), map(), map(), map(), map() | nil) ::
              {:ok, map()} | {:error, term()}
end
