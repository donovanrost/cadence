defmodule Cadence.History.Context do
  @moduledoc """
  What the recipe needs to know about the world it writes history into: the mission, the fleet, the
  stations, the people, the command catalog and the telemetry points, as ids.

  The aged build reads them from the seeded stack (`dev/aged/context.exs`); a scaling fixture builds
  them from its own spacecraft with `new/1`. Times are naive UTC.
  """

  alias Cadence.Boundary.Ids

  @enforce_keys [
    :organization_id,
    :mission_id,
    :spacecraft,
    :stations,
    :operators,
    :commands,
    :points
  ]
  defstruct [
    :organization_id,
    :mission_id,
    :mission_model_revision_id,
    :runtime_plan_id,
    :spacecraft,
    :stations,
    :operators,
    :commands,
    :points,
    :packets,
    :provider_account_id,
    :planning_policy,
    provider_account_version: 1,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry",
    anchor: nil,
    history_end: nil
  ]

  @type t :: %__MODULE__{}

  @doc "Builds a context from a decoded JSON document and the two instants that bound the history."
  @spec from_map(map(), NaiveDateTime.t(), NaiveDateTime.t()) :: t()
  def from_map(map, anchor, history_end) do
    %__MODULE__{
      organization_id: map["organization_id"],
      mission_id: map["mission_id"],
      mission_model_revision_id: map["mission_model_revision_id"],
      runtime_plan_id: map["runtime_plan_id"],
      data_source_id: map["data_source_id"],
      binding_id: map["binding_id"],
      spacecraft: map["spacecraft"],
      stations: map["stations"],
      operators: map["operators"],
      commands: Map.new(map["commands"], &{&1["name"], &1}),
      points: map["points"],
      packets: Map.new(map["packets"] || [], &{&1["name"], &1}),
      provider_account_id: map["provider_account_id"],
      provider_account_version: map["provider_account_version"] || 1,
      planning_policy: map["planning_policy"],
      anchor: anchor,
      history_end: history_end
    }
  end

  @doc """
  A small fixture context for scaling tests that have no seeded stack: `count` spacecraft, or the
  caller's own (`opts[:spacecraft]`, maps with `id`, `scid`, `name`, `endpoint`), in the caller's
  organization and mission (`opts[:organization_id]`, `opts[:mission_id]`).
  """
  @spec fixture(pos_integer(), NaiveDateTime.t(), NaiveDateTime.t(), keyword()) :: t()
  def fixture(count, anchor, history_end, opts \\ []) do
    spacecraft =
      Keyword.get_lazy(opts, :spacecraft, fn ->
        for i <- 1..count,
            do: %{
              "id" => "spacecraft-fixture-#{i}",
              "scid" => i,
              "name" => "FIXTURE-#{i}",
              "endpoint" => Ids.managed_source_endpoint_id("spacecraft-fixture-#{i}")
            }
      end)

    stations =
      for s <- 1..3,
          do: %{
            "id" => "ground_station_fixture_#{s}",
            "code" => "ST#{s}",
            "name" => "Station #{s} (Fixture)",
            "transport_id" => "transport-fixture-#{s}",
            "transport_version" => 1,
            "profile_id" => "provider_profile_fixture_#{s}",
            "provider_id" => "provider_fixture"
          }

    commands =
      for name <- ~w(NOOP RESET_COUNTERS SET_MODE),
          do: %{"id" => "semantic:command:#{name}", "name" => name, "display_name" => name}

    points =
      for {packet, names} <- [
            {"HK", ~w(sc_mode cmd_reject_count error_count)},
            {"EPS", ~w(bus_voltage)}
          ],
          name <- names,
          do: %{
            "id" => "#{packet}.#{name}",
            "name" => name,
            "packet" => packet,
            "packet_definition_id" => "packet_def_#{packet}",
            "version" => 1,
            "parameter_id" => "semantic:parameter:#{packet}.#{name}",
            "data_type" => "uint",
            "unit" => nil
          }

    from_map(
      %{
        "organization_id" => Keyword.get(opts, :organization_id, "org_fixture"),
        "mission_id" => Keyword.get(opts, :mission_id, "mission_fixture"),
        "mission_model_revision_id" => "revision_fixture",
        "runtime_plan_id" => "plan_fixture",
        "data_source_id" => "managed_questdb_primary",
        "binding_id" => "default_flight_telemetry",
        "spacecraft" => spacecraft,
        "stations" => stations,
        "operators" => [
          %{"id" => "user_fixture_1", "name" => "Operator One"},
          %{"id" => "user_fixture_2", "name" => "Operator Two"}
        ],
        "commands" => commands,
        "points" => points,
        "packets" => [],
        "provider_account_id" => "provider_account_fixture"
      },
      anchor,
      history_end
    )
  end
end
