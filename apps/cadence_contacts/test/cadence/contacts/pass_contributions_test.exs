defmodule Cadence.Contacts.PassContributionsTest do
  use ExUnit.Case, async: false

  alias Cadence.Contacts.PassContributions

  defmodule Marker do
    @moduledoc false
    @behaviour Cadence.Contacts.PassContributions.Contracts.PassContribution

    @impl true
    def decorate(_request, passes, :list), do: Map.new(passes, &{&1.id, %{marker: &1.id}})
    def decorate(_request, _passes, :detail), do: %{}

    @impl true
    def attention_fields(item), do: %{marked: item.id}
  end

  defmodule Overrider do
    @moduledoc false
    @behaviour Cadence.Contacts.PassContributions.Contracts.PassContribution

    @impl true
    def decorate(_request, passes, _level), do: Map.new(passes, &{&1.id, %{marker: "later"}})
  end

  @request %{organization_id: "o", mission_id: "m", now: ~U[2026-12-01 00:00:00Z]}

  setup do
    previous = Application.get_env(:cadence_contacts, :pass_contributions)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_contacts, :pass_contributions, previous),
        else: Application.delete_env(:cadence_contacts, :pass_contributions)
    end)
  end

  test "nothing registered leaves rows and attention objects as they are" do
    Application.put_env(:cadence_contacts, :pass_contributions, [])

    assert PassContributions.decorate(@request, [%{id: "a"}], :list) == [%{id: "a"}]
    assert PassContributions.attention_fields(%{id: "x"}) == %{}
  end

  test "each entry is merged into its own row, later modules after earlier ones" do
    Application.put_env(:cadence_contacts, :pass_contributions, [Marker])

    assert PassContributions.decorate(@request, [%{id: "a"}, %{id: "b"}], :list) ==
             [%{id: "a", marker: "a"}, %{id: "b", marker: "b"}]

    assert PassContributions.decorate(@request, [%{id: "a"}], :detail) == [%{id: "a"}]

    Application.put_env(:cadence_contacts, :pass_contributions, [Marker, Overrider])

    assert [%{marker: "later"}] = PassContributions.decorate(@request, [%{id: "a"}], :list)
  end

  test "attention fields are merged from the modules that implement the callback" do
    Application.put_env(:cadence_contacts, :pass_contributions, [Marker, Overrider])

    assert PassContributions.attention_fields(%{id: "x"}) == %{marked: "x"}
  end
end
