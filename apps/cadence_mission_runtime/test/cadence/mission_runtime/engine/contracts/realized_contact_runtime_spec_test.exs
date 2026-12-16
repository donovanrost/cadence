defmodule Cadence.MissionRuntime.Engine.Contracts.RealizedContactRuntimeSpecTest do
  use ExUnit.Case, async: true

  alias Cadence.DataFixtures.ListenerAuthorizations, as: Fixtures
  alias Cadence.MissionRuntime.Engine.Contracts.RealizedContactRuntimeSpec

  defp attrs(extra \\ %{}) do
    Map.merge(
      %{
        realized_contact_id: "contact_1",
        mission_id: "mission_1",
        source_endpoint_refs: ["source_1"],
        contact_intents: [:command_window],
        clock_mode: :replay,
        initial_time: DateTime.from_unix!(1_700_100_000, :second),
        paths: [
          %{
            path_id: "path_1",
            direction: :downlink,
            selection_role: :selected,
            source_endpoint_ref: "source_1"
          }
        ]
      },
      extra
    )
  end

  defp authorization(opts \\ []) do
    Fixtures.authorization(
      Keyword.merge(
        [
          organization_id: "org_1",
          mission_id: "mission_1",
          delivery_binding_id: "transport_1",
          credential_ref: "cred_1"
        ],
        opts
      )
    )
  end

  test "carries the leased authorizations outside its content hash" do
    {:ok, plain} = RealizedContactRuntimeSpec.new(attrs())
    assert plain.listener_authorizations == %{}

    first = authorization(issued_at: ~U[2026-12-13 12:00:00.000000Z])
    renewed = authorization(issued_at: ~U[2026-12-13 12:00:30.000000Z])
    revoked = authorization(verdict: {:ineligible, :wrong_binding})

    {:ok, with_first} =
      RealizedContactRuntimeSpec.new(attrs(%{listener_authorizations: %{"profile_1" => first}}))

    {:ok, with_renewed} =
      RealizedContactRuntimeSpec.new(attrs(%{listener_authorizations: %{"profile_1" => renewed}}))

    {:ok, with_revoked} =
      RealizedContactRuntimeSpec.new(attrs(%{listener_authorizations: %{"profile_1" => revoked}}))

    assert with_first.listener_authorizations == %{"profile_1" => first}

    for spec <- [with_first, with_renewed, with_revoked] do
      assert spec.content_sha256 == plain.content_sha256
    end
  end

  test "refuses authorizations that are not a map of listener authorizations" do
    for invalid <- [[], %{"profile_1" => :eligible}, %{1 => authorization()}] do
      assert {:error, {:invalid_realized_contact_runtime_spec, :listener_authorizations}} =
               RealizedContactRuntimeSpec.new(attrs(%{listener_authorizations: invalid}))
    end
  end
end
