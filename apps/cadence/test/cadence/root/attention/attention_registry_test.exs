# planes:home root
defmodule Cadence.Attention.RegistryCompositionTest do
  @moduledoc """
  The composition of the attention registry: every module that implements an attention behaviour is
  listed under `config :cadence_attention, :attention_sources` / `:attention_actors`, the source names are
  unique, every source that declares actions has an actor, and every actor serves registered sources.
  """
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Contracts.{Actor, Directory, Source}
  alias Cadence.Attention.Issues.Registry

  defp implementations(behaviour) do
    [
      :cadence_fleet,
      :cadence_data_connections,
      :cadence_ground_network,
      :cadence_contacts,
      :cadence_contact_planning,
      :cadence_telemetry,
      :cadence_commanding,
      :cadence_workspace,
      :cadence_management,
      :cadence_data,
      :cadence_control,
      :cadence_reads,
      :cadence
    ]
    |> Enum.flat_map(&Application.spec(&1, :modules))
    |> Enum.filter(fn module ->
      Code.ensure_loaded?(module) and
        behaviour in Keyword.get(module.module_info(:attributes), :behaviour, [])
    end)
    |> Enum.reject(&(&1 |> Atom.to_string() |> String.contains?("Test")))
    |> Enum.sort()
  end

  test "every source implementation is registered, once, under a unique name" do
    assert Enum.sort(Registry.sources()) == implementations(Source)

    names = Enum.map(Registry.sources(), & &1.source())
    assert names == Enum.uniq(names)
  end

  test "every actor implementation is registered and serves registered sources" do
    assert Enum.sort(Registry.actors()) == implementations(Actor)

    names = Enum.map(Registry.sources(), & &1.source())

    for actor <- Registry.actors(), source <- actor.sources() do
      assert source in names, "#{inspect(actor)} serves unregistered source #{source}"
    end
  end

  test "a source that declares actions has an actor" do
    for source <- Registry.sources(), source.actions() != [] do
      assert {:ok, _actor} = Registry.actor(source.source()), "no actor for #{source.source()}"
    end
  end

  test "the directory is registered and implements its behaviour" do
    assert [directory] = implementations(Directory)
    assert Registry.directory() == directory
  end
end
