defmodule Cadence.Management.ApplicationInputs do
  @moduledoc """
  Adapts spacecraft drafts to desired application inputs without confusing applied stamps with
  edits. The inputs themselves belong to the applications' areas: each registers an
  `Cadence.Management.Applications.Contracts.InputSource` in `:application_input_sources`. With
  one source its basis is the basis; with several the bases are folded into one digest, in
  registration order.
  """

  alias Cadence.Boundary.ContentBasis

  @spec basis(map(), binary()) :: binary()
  def basis(mission, spacecraft_id),
    do: mission |> bases([spacecraft_id]) |> Map.fetch!(spacecraft_id)

  @doc """
  `basis/2` for many spacecraft in a fixed number of queries (`%{spacecraft_id => basis}`), so a
  fleet activation doesn't reload the mission's bindings once per spacecraft.
  """
  @spec bases(map(), [binary()]) :: %{binary() => binary()}
  def bases(_mission, []), do: %{}

  def bases(mission, spacecraft_ids) when is_list(spacecraft_ids) do
    case sources() do
      [source] ->
        source.bases(mission, spacecraft_ids)

      sources ->
        parts = Enum.map(sources, & &1.bases(mission, spacecraft_ids))

        Map.new(spacecraft_ids, fn id ->
          {id,
           ContentBasis.digest("application_inputs", 1,
             bases: Enum.map(parts, &Map.fetch!(&1, id))
           )}
        end)
    end
  end

  @doc "Persists a saved draft's inputs through every source; each gets the document the last kept."
  def persist(scope, mission, spacecraft, document, catalog) do
    Enum.reduce_while(sources(), {:ok, document}, fn source, {:ok, document} ->
      case source.persist(scope, mission, spacecraft, document, catalog) do
        {:ok, document} -> {:cont, {:ok, document}}
        error -> {:halt, error}
      end
    end)
  end

  defp sources, do: Application.get_env(:cadence_management, :application_input_sources, [])
end
