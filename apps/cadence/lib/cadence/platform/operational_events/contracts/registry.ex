defmodule Cadence.Platform.OperationalEvents.Contracts.Registry do
  @moduledoc """
  The vocabularies planes registered with the event store, merged into one snapshot.

  The list of vocabulary modules is composition: `config :cadence, :operational_event_vocabularies`.
  A snapshot is a plain map; take one per call (a list decode, a retention sweep) and pass it down
  instead of merging again per event.
  """

  @type snapshot :: %{
          kinds: %{binary() => atom()},
          kind_names: [atom()],
          retention: %{atom() => atom()},
          subject_kinds: %{binary() => atom()},
          source_record_kinds: %{binary() => atom()},
          classes: [map()]
        }

  @doc "The configured vocabulary modules."
  @spec vocabularies() :: [module()]
  def vocabularies, do: Application.get_env(:cadence, :operational_event_vocabularies, [])

  @doc "Merges `modules` (default: the configured vocabularies) into a snapshot. Raises on a duplicate kind."
  @spec snapshot([module()]) :: snapshot()
  def snapshot(modules \\ vocabularies()) do
    specs = Enum.flat_map(modules, &kind_specs/1)
    names = Enum.map(specs, & &1.kind)

    case names -- Enum.uniq(names) do
      [] ->
        :ok

      [duplicate | _] ->
        raise ArgumentError, "operational event kind registered twice: #{inspect(duplicate)}"
    end

    %{
      kinds: Map.new(names, &{Atom.to_string(&1), &1}),
      kind_names: names,
      retention: Map.new(specs, &{&1.kind, &1.retention}),
      subject_kinds: names_by_string(modules, :subject_kinds),
      source_record_kinds: names_by_string(modules, :source_record_kinds),
      classes: Enum.flat_map(modules, &optional(&1, :retention_classes))
    }
  end

  @doc "The kind atom for a persisted or given kind. Raises `ArgumentError` outside the registry."
  @spec kind!(snapshot(), atom() | binary()) :: atom()
  def kind!(%{kinds: kinds}, value) when is_atom(value) and not is_nil(value) do
    if value in Map.values(kinds), do: value, else: unsupported!("kind", value)
  end

  def kind!(%{kinds: kinds}, value) when is_binary(value) do
    case Map.fetch(kinds, value) do
      {:ok, kind} -> kind
      :error -> unsupported!("kind", value)
    end
  end

  def kind!(_snapshot, value), do: unsupported!("kind", value)

  @doc "Resolves `value` in the named closed set (`:subject_kinds` or `:source_record_kinds`)."
  @spec known!(snapshot(), :subject_kinds | :source_record_kinds, atom() | binary(), atom()) ::
          atom()
  def known!(snapshot, set, value, label) do
    names = Map.fetch!(snapshot, set)

    cond do
      is_binary(value) and Map.has_key?(names, value) -> Map.fetch!(names, value)
      is_atom(value) and Map.has_key?(names, Atom.to_string(value)) -> value
      true -> unsupported!(Atom.to_string(label), value)
    end
  end

  defp kind_specs(module), do: module.kinds()

  defp names_by_string(modules, callback) do
    modules
    |> Enum.flat_map(&optional(&1, callback))
    |> Map.new(&{Atom.to_string(&1), &1})
  end

  defp optional(module, callback) do
    Code.ensure_loaded(module)
    if function_exported?(module, callback, 0), do: apply(module, callback, []), else: []
  end

  defp unsupported!(label, value),
    do: raise(ArgumentError, "unsupported #{label}: #{inspect(value)}")
end
