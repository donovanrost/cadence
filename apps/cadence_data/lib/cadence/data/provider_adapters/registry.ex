defmodule Cadence.Data.ProviderAdapters.Registry do
  @moduledoc """
  Registry of first-party provider adapters available to the Cadence runtime.
  """

  alias Cadence.Data.ProviderAdapters.TCPSocket

  @type t :: %{required(atom()) => module()}

  @spec default() :: t()
  def default do
    %{
      tcp_socket: TCPSocket
    }
  end

  @spec fetch_module(atom()) :: {:ok, module()} | {:error, term()}
  def fetch_module(adapter_key) when is_atom(adapter_key) do
    case Map.fetch(default(), adapter_key) do
      # Callers probe optional callbacks with `function_exported?/3`, which is false for a module
      # that is not loaded yet; hand out the module loaded.
      {:ok, module} -> {:ok, ensure_loaded(module)}
      :error -> {:error, {:unknown_provider_adapter, adapter_key}}
    end
  end

  defp ensure_loaded(module) do
    {:module, ^module} = Code.ensure_loaded(module)
    module
  end
end
