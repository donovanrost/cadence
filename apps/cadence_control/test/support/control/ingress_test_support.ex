defmodule Cadence.IngressTestSupport do
  @moduledoc false
  # Test-only composition of the ingress steps the removed `Cadence` facade used to bundle:
  # resolve the raw evidence, process it through the mission runtime (the mission's active
  # activation decides the dispatch), and optionally persist the result.

  alias Cadence.ActivationFixtures
  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Control.Ingress, as: ControlIngress
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Management.Governance
  alias Cadence.Management.SourceEndpoints
  alias Cadence.MissionRuntime.Engine

  @spec process_telemetry_ingress(RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence) do
    with {:ok, %RawEvidence{} = resolved_raw_evidence} <-
           SourceEndpoints.resolve_raw_evidence(raw_evidence) do
      Engine.process_telemetry_ingress(resolved_raw_evidence)
    end
  end

  @doc """
  Persists and activates `binding_set`, then processes `raw_evidence` through the mission runtime
  the activation configures. The activation, not the caller, decides the dispatch.
  """
  @spec process_telemetry_ingress_under(RawEvidence.t(), BindingSet.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_telemetry_ingress_under(%RawEvidence{} = raw_evidence, %BindingSet{} = binding_set) do
    with {:ok, _activation} <- persist_and_activate(binding_set) do
      process_telemetry_ingress(raw_evidence)
    end
  end

  @spec process_and_persist_telemetry_ingress(RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_and_persist_telemetry_ingress(%RawEvidence{} = raw_evidence) do
    ControlIngress.process_and_persist(raw_evidence)
  end

  # The mission needs its row first, as in production; the set is then org-scoped like any other.
  defp persist_and_activate(%BindingSet{organization_id: nil} = binding_set) do
    organization_id = ActivationFixtures.ensure_mission_org(binding_set.mission_id)
    persist_and_activate(%{binding_set | organization_id: organization_id})
  end

  defp persist_and_activate(%BindingSet{organization_id: organization_id} = binding_set) do
    with {:ok, %BindingSet{} = persisted} <-
           Governance.persist_binding_set(organization_id, binding_set) do
      ActivationFixtures.activate_binding_set(
        organization_id,
        persisted.mission_id,
        persisted.binding_set_id,
        persisted.version,
        []
      )
    end
  end
end
