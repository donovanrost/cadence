defmodule CadenceWeb.Observability.Area do
  @moduledoc """
  The `cadence.area` of the console edge (QA F3b): which product area a request or channel step
  belongs to.

  The console's controllers and channels are grouped by area: `CadenceWeb.Console.<Area>.<Name>`
  (`Console.ContactPlanning.ContactPlanController` is `contact_planning`, `Console.Fleet.*` is
  `fleet`). The namespace is exact (the directory layout is the grouping, and the architecture
  checker holds areas apart), so it is read straight from the module; the area map is keyed by
  feature and has no row for web modules. A module outside `Console.<Area>` (the shell, the auth
  and session plugs, error views, dev routes) is the edge itself: `web`. Anything that is not a
  module is `unknown`.

  `attach/0` puts the value on the request's server span when the router has chosen the route.
  """

  alias Cadence.Platform.Observability

  @web "web"
  @handler {__MODULE__, :router_dispatch}

  @doc "Attaches the router-dispatch handler (idempotent)."
  @spec attach() :: :ok
  def attach do
    case :telemetry.attach(
           @handler,
           [:phoenix, :router_dispatch, :start],
           &__MODULE__.handle_dispatch/4,
           nil
         ) do
      :ok -> :ok
      {:error, :already_exists} -> :ok
    end
  end

  @doc false
  def handle_dispatch(_event, _measurements, %{plug: plug}, _config) do
    OpenTelemetry.Tracer.set_attribute("cadence.area", of_module(plug))
  end

  def handle_dispatch(_event, _measurements, _metadata, _config), do: :ok

  @doc "The area of a controller, channel or plug module: an area name, `web` or `unknown`."
  @spec of_module(term()) :: String.t()
  def of_module(module) when is_atom(module) and not is_nil(module) do
    case Module.split(module) do
      ["CadenceWeb", "Console", segment | _rest] -> console_area(segment)
      ["CadenceWeb" | _rest] -> @web
      _other -> Observability.unknown_area()
    end
  rescue
    ArgumentError -> Observability.unknown_area()
  end

  def of_module(_module), do: Observability.unknown_area()

  defp console_area(segment) do
    case Observability.area_name(Macro.underscore(segment)) do
      "unknown" -> @web
      area -> area
    end
  end
end
