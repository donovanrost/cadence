defmodule Cadence.Platform.ProcessNamespace do
  @moduledoc """
  Shared construction and validation for the per-plane `ProcessNamespace` structs
  (`Control`, `Runtime`, `Commanding`).

  A namespace is the set of explicit process addresses owned by one supervision
  root. Callers provide existing atoms (or, where a plane allows it, registered
  server names) so constructing a namespace never creates atoms dynamically.
  Each plane keeps its own struct, field list and `default/0`; this module holds
  the parts that were identical.
  """

  @type registered_name :: atom() | {:global, term()} | {:via, module(), term()}

  @doc """
  Builds `module`'s struct from `attributes` and validates every field.

  By default every field must be an atom. With `registered_names: true`, every
  field except `:registry` may also be a `{:global, term}` or
  `{:via, module, term}` server name.
  """
  @spec new!(module(), keyword() | map(), keyword()) :: struct()
  def new!(module, attributes, opts \\ [])
      when is_atom(module) and (is_list(attributes) or is_map(attributes)) do
    namespace = struct!(module, attributes)
    registered_names? = Keyword.get(opts, :registered_names, false)

    namespace |> Map.from_struct() |> Enum.each(&validate_field!(&1, registered_names?))

    namespace
  end

  @doc "The `Registry` via-tuple for `key` in `registry`."
  @spec via(atom(), term()) :: {:via, Registry, {atom(), term()}}
  def via(registry, key), do: {:via, Registry, {registry, key}}

  defp validate_field!({:registry, value}, true) when is_atom(value), do: :ok

  defp validate_field!({:registry, value}, true),
    do: raise(ArgumentError, "registry must be an existing atom, got: #{inspect(value)}")

  defp validate_field!({_field, value}, _registered_names?) when is_atom(value), do: :ok

  defp validate_field!({field, value}, true) do
    if registered_name?(value) do
      :ok
    else
      raise ArgumentError,
            "#{field} must be an existing atom or registered server name, got: #{inspect(value)}"
    end
  end

  defp validate_field!({field, value}, false),
    do: raise(ArgumentError, "#{field} must be an existing atom, got: #{inspect(value)}")

  defp registered_name?({:global, _term}), do: true
  defp registered_name?({:via, module, _term}) when is_atom(module), do: true
  defp registered_name?(_value), do: false
end
