defmodule Cadence.Management.Configuration.Kinds do
  @moduledoc """
  Registry of `Cadence.Platform.ConfigKind` implementations: the kinds the activation participants
  contribute (`Participants.kinds/0`, `config :cadence_management, :activation_participants`),
  ordered by phase and then by registration.

  Kinds live in the context that owns the entity. The change-set core reaches them only through
  the participants, so it has no compile-time dependency on those contexts.
  """

  alias Cadence.Management.ActivationParticipants

  # Optional callbacks are probed with `function_exported?/3`, which is false for a module that
  # isn't loaded yet, so every kind is loaded here.
  @spec all() :: [module()]
  def all do
    kinds = Enum.map(ActivationParticipants.kinds(), &elem(&1, 0))
    Enum.each(kinds, &Code.ensure_loaded!/1)
    kinds
  end

  @spec fetch(String.t()) :: {:ok, module()} | {:error, :unknown_kind}
  def fetch(kind) when is_binary(kind) do
    case Enum.find(all(), &(&1.kind() == kind)) do
      nil -> {:error, :unknown_kind}
      module -> {:ok, module}
    end
  end

  def fetch(_kind), do: {:error, :unknown_kind}

  @doc "The lane a kind's changes stage in, as stored on a change set: `\"configuration\"` unless the kind says otherwise."
  @spec lane(module()) :: String.t()
  def lane(kind) when is_atom(kind) do
    if function_exported?(kind, :lane, 0), do: Atom.to_string(kind.lane()), else: "configuration"
  end

  @spec fetch!(String.t()) :: module()
  def fetch!(kind) do
    {:ok, module} = fetch(kind)
    module
  end
end
