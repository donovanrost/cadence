defmodule Cadence.Platform.Supervisor do
  @moduledoc """
  The Platform layer's root supervisor: the repo, the pub/sub and the layer's caches, then the
  event bus. It takes the layer's own `Cadence.Platform.Composition` as `composition:`; started
  without one it captures the production composition from application config.
  """

  use Supervisor

  alias Cadence.Platform.Composition

  def child_spec(opts) do
    composition = composition(opts)

    %{
      id: composition.platform_supervisor_name,
      start: {__MODULE__, :start_link, [Keyword.put(opts, :composition, composition)]},
      type: :supervisor
    }
  end

  def start_link(opts \\ []) do
    composition = composition(opts)
    opts = Keyword.put(opts, :composition, composition)

    case composition.platform_supervisor_name do
      nil -> Supervisor.start_link(__MODULE__, opts)
      name -> Supervisor.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(opts) do
    composition = composition(opts)

    children =
      composition.platform_children ++
        [{Cadence.Platform.EventBus, composition.event_bus_child_opts}]

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp composition(opts) do
    case Keyword.fetch(opts, :composition) do
      {:ok, %Composition{} = composition} ->
        composition

      :error ->
        compatibility_opts =
          []
          |> copy_option(opts, :name, :platform_supervisor_name)
          |> copy_option(opts, :platform_children)
          |> copy_option(opts, :event_bus_child_opts)

        Composition.from_application(compatibility_opts)
    end
  end

  defp copy_option(target, source, source_key, target_key \\ nil) do
    case Keyword.fetch(source, source_key) do
      {:ok, value} -> Keyword.put(target, target_key || source_key, value)
      :error -> target
    end
  end
end
