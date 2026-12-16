defmodule Cadence.Control.Ingress do
  @moduledoc """
  Control-plane handoff from mutable source configuration to exact data-plane
  ingress evidence.
  """

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Management.SourceEndpoints
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Ingress, as: RuntimeIngress

  @spec process_and_persist(RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_and_persist(%RawEvidence{} = raw_evidence) do
    with {:ok, %RawEvidence{} = resolved_raw_evidence} <-
           SourceEndpoints.resolve_raw_evidence(raw_evidence) do
      RuntimeIngress.process_and_persist(resolved_raw_evidence)
    end
  end
end
