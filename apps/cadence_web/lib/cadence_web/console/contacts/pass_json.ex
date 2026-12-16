defmodule CadenceWeb.Console.Contacts.PassJSON do
  @moduledoc "Wire shape of the console passes read. Contract: docs/apogee/api/contacts.md."

  @spec passes(map()) :: map()
  def passes(result) do
    Map.take(result, [:from, :to, :passes, :counts, :history_counts])
  end
end
