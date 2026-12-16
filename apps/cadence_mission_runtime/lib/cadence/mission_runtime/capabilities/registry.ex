defmodule Cadence.MissionRuntime.Capabilities.Registry do
  @moduledoc """
  Registry of the capability families available to the Cadence runtime: the ones the configured
  runtime plug-ins provide (`Cadence.MissionRuntime.Engine.Plugins`). It names no family.
  """

  alias Cadence.Capability.{DefinitionRegistry, Descriptor, ValidationContext}
  alias Cadence.Capability.Dispatch.{BindingRule, CapabilityInstance}
  alias Cadence.MissionRuntime.Engine.Plugins

  @type t :: %{required(atom()) => module()}

  @doc "The capability families of the configured runtime plug-ins (`Plugins.families/0`)."
  @spec default() :: t()
  def default, do: Plugins.families()

  @doc "The keys of the first-party transport-extension families."
  @spec transport_family_keys() :: [atom()]
  def transport_family_keys do
    for {family_key, family_module} <- default(),
        match?(%Descriptor{kind: :transport_extension}, family_module.descriptor()),
        do: family_key
  end

  @spec fetch(t(), atom()) :: {:ok, module()} | :error
  def fetch(registry, family_key) when is_map(registry) and is_atom(family_key) do
    Map.fetch(registry, family_key)
  end

  @spec fetch_descriptor(t(), atom()) :: {:ok, Descriptor.t()} | {:error, term()}
  def fetch_descriptor(registry, family_key) when is_map(registry) and is_atom(family_key) do
    DefinitionRegistry.fetch_descriptor(registry, family_key)
  end

  @spec validate_binding_rule(t(), BindingRule.t(), ValidationContext.t()) ::
          :ok | {:error, term()}
  def validate_binding_rule(
        registry,
        %BindingRule{handler_key: family_key} = binding_rule,
        %ValidationContext{} = validation_context
      )
      when is_map(registry) and is_atom(family_key) do
    DefinitionRegistry.validate_binding_rule(registry, binding_rule, validation_context)
  end

  @spec validate_capability_instance(t(), CapabilityInstance.t(), ValidationContext.t()) ::
          :ok | {:error, term()}
  def validate_capability_instance(
        registry,
        %CapabilityInstance{family_key: family_key} = capability_instance,
        %ValidationContext{} = validation_context
      )
      when is_map(registry) and is_atom(family_key) do
    DefinitionRegistry.validate_capability_instance(
      registry,
      capability_instance,
      validation_context
    )
  end
end
