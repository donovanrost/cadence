defmodule CadenceWeb.Observability.AreaTest do
  use ExUnit.Case, async: true

  require OpenTelemetry.Tracer
  require Record

  alias Cadence.Platform.Observability
  alias CadenceWeb.Observability.Area

  Record.defrecordp(
    :span,
    Record.extract(:span, from_lib: "opentelemetry/include/otel_span.hrl")
  )

  test "a console controller or channel is its area, by the namespace" do
    assert Area.of_module(CadenceWeb.Console.Fleet.SpacecraftController) == "fleet"

    assert Area.of_module(CadenceWeb.Console.ContactPlanning.ContactPlanController) ==
             "contact_planning"

    assert Area.of_module(CadenceWeb.Console.DataConnections.DataSourceController) ==
             "data_connections"

    assert Area.of_module(CadenceWeb.Console.GroundNetwork.CommsController) == "ground_network"
    assert Area.of_module(CadenceWeb.Console.Attention.ActionQueueController) == "attention"
    assert Area.of_module(CadenceWeb.Console.Platform.SessionController) == "platform"
    assert Area.of_module(CadenceWeb.Console.Workspace.MissionChannel) == "workspace"
  end

  test "the edge itself is web, a non-module is a visible unknown" do
    assert Area.of_module(CadenceWeb.Console.Shell) == "web"
    assert Area.of_module(CadenceWeb.Console.Plugs.APISession) == "web"
    assert Area.of_module(CadenceWeb.ErrorJSON) == "web"
    assert Area.of_module(Plug.Swoosh.MailboxPreview) == "unknown"
    assert Area.of_module(nil) == "unknown"
    assert Area.of_module("x") == "unknown"
  end

  test "every console route maps to a real value, and the console routes that are not web are areas" do
    plugs =
      CadenceWeb.Router.__routes__()
      |> Enum.map(& &1.plug)
      |> Enum.uniq()

    values = plugs |> Enum.map(&Area.of_module/1) |> Enum.uniq()
    known = ["web", "unknown" | Observability.area_names()]
    assert values -- known == []

    unknown = for plug <- plugs, Area.of_module(plug) == "unknown", do: plug
    # Only forwarded plugs (the dev mailbox preview) are not Cadence modules.
    assert Enum.all?(unknown, &(not String.starts_with?(inspect(&1), "CadenceWeb")))
  end

  test "the router's dispatch puts cadence.area on the current span" do
    :otel_simple_processor.set_exporter(:otel_exporter_pid, self())
    Area.attach()

    # Attached to the router's event, and called directly: executing the shared event with
    # synthetic metadata makes the OpentelemetryPhoenix and Phoenix.Logger handlers on it raise, and
    # telemetry detaches a raising handler for the whole VM (BUG-ORCH-8).
    assert Enum.any?(
             :telemetry.list_handlers([:phoenix, :router_dispatch, :start]),
             &(&1.id == {Area, :router_dispatch})
           )

    name = "area-#{System.unique_integer([:positive])}"

    OpenTelemetry.Tracer.with_span name do
      Area.handle_dispatch(
        [:phoenix, :router_dispatch, :start],
        %{},
        %{plug: CadenceWeb.Console.Telemetry.AlarmController},
        nil
      )
    end

    assert_receive {:span, span(name: ^name, attributes: attributes)}, 1_000
    assert %{"cadence.area" => "telemetry"} = :otel_attributes.map(attributes)
  end
end
