defmodule Cadence.Contacts.PassContributions do
  @moduledoc """
  The registered `Cadence.Contacts.PassContributions.Contracts.PassContribution` modules
  (`config :cadence_contacts, :pass_contributions`, in the root's composition), asked in list order.

  `decorate/3` merges every module's fields into the pass rows; `attention_fields/1` merges the
  fields they add to an attention item's wire object. A deployment that registers none gets the
  rows and the object as they are.
  """

  alias Cadence.Contacts.PassContributions.Contracts.PassContribution

  @doc "The passes with each registered contribution's fields merged in, in the order given."
  @spec decorate(PassContribution.request(), [map()], PassContribution.level()) :: [map()]
  def decorate(request, passes, level) do
    entries = Enum.map(modules(), & &1.decorate(request, passes, level))

    Enum.map(passes, fn pass ->
      Enum.reduce(entries, pass, fn entry, row -> Map.merge(row, Map.get(entry, pass.id, %{})) end)
    end)
  end

  @doc "The fields the registered contributions add to the wire `attention` object of `item`."
  @spec attention_fields(map()) :: map()
  def attention_fields(item) do
    for module <- modules(),
        Code.ensure_loaded?(module) and function_exported?(module, :attention_fields, 1),
        reduce: %{} do
      fields -> Map.merge(fields, module.attention_fields(item))
    end
  end

  defp modules, do: Application.get_env(:cadence_contacts, :pass_contributions, [])
end
