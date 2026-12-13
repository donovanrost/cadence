defmodule Cadence.Control.ActivationGenerations.Contracts.OperationalEvents do
  @moduledoc """
  Operational events of binding-set activation (the operational event vocabulary of this feature).

  `binding_set_activated` is built here from a `BindingSetActivation`; `activation_resumed` and
  `activation_superseded` are written by `Control.Activations.Resume` and
  `Management.Activations.Lifecycle` through `Event.new/1` and registered here so the store accepts them.
  The payload of `binding_set_activated` carries `binding_set_id`, `binding_set_version`,
  `activation_id`, `generation` and `binding_set_content_sha256`; the binding-set interval projection in
  Reads reads those keys.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  alias Cadence.Control.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    [
      %{kind: :binding_set_activated, retention: :kept},
      %{kind: :activation_resumed, retention: :kept},
      %{kind: :activation_superseded, retention: :kept}
    ]
  end

  @impl true
  def subject_kinds, do: [:binding_set]

  @impl true
  def source_record_kinds, do: [:activation_request, :binding_set_activation]

  @spec from_binding_set_activation(BindingSetActivation.t()) :: Event.t()
  def from_binding_set_activation(%BindingSetActivation{} = activation) do
    Event.new(%{
      event_id: "operational_event:binding_set_activation:#{activation.activation_id}",
      organization_id: activation.organization_id,
      mission_id: activation.mission_id,
      occurred_at: activation.activated_at,
      recorded_at: activation.activated_at,
      effective_at: activation.activated_at,
      category: :runtime,
      kind: :binding_set_activated,
      severity: :info,
      actor: %{kind: :system},
      subject: %{kind: :binding_set, id: activation.binding_set_id},
      causality: %{
        correlation_id: activation.binding_set_id,
        source_record_kind: :binding_set_activation,
        source_record_id: activation.activation_id
      },
      payload: %{
        binding_set_id: activation.binding_set_id,
        binding_set_version: activation.binding_set_version,
        activation_id: activation.activation_id,
        generation: activation.generation,
        binding_set_content_sha256: activation.binding_set_content_sha256
      },
      current: %{
        binding_set_id: activation.binding_set_id,
        binding_set_version: activation.binding_set_version,
        activation_id: activation.activation_id,
        generation: activation.generation,
        binding_set_content_sha256: activation.binding_set_content_sha256
      },
      metadata: activation.metadata
    })
  end
end
