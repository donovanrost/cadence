defmodule Cadence.Management.Spacecraft.ConfigKinds.SwitchCompatibility do
  @moduledoc """
  Derived check (L22): HOLDs when a change set turns a spacecraft's commanding or telemetry
  switch. Sentences are ux's (U40):

  - `commanding_command_in_flight` (blocking) and `commanding_disabled_cancels_commands`
    (acknowledge): commanding's HOLDs for a spacecraft whose commanding the set turns off. They
    come from the activation participants (`Participants.assess/3`), ahead of the telemetry ones.
  - `telemetry_disabled` (acknowledge): after the apply its telemetry isn't decoded.
  - `telemetry_packet_inputs_required` (blocking): telemetry turned on for a spacecraft whose
    configuration names no packets to decode.
  - `telemetry_app_not_installed` (blocking, one item for every such spacecraft): telemetry
    turned on without the telemetry app installed. A change set doesn't install applications
    (director 11-15). `details`: `app_key`, `app_name` (the console links Setup › Apps). U63.

  Never staged. The configured generation builder reads what would change.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Management.ActivationParticipants
  alias Cadence.Management.ActivationParticipants.Contracts.FleetDelta
  alias Cadence.Management.Applications.Registry
  alias Cadence.Management.ConfigurationSettings
  alias Cadence.Platform.ConfigFields, as: F

  @impl true
  def kind, do: "switch_compatibility"

  @impl true
  def id_prefix, do: "switch"

  @impl true
  def load(_organization_id, _mission_id, _ids), do: %{}

  @impl true
  def normalize(_action, _id, _document), do: {:error, [F.error("", "This check isn't staged")]}

  @impl true
  def validate(_organization_id, _mission_id, _action, _entity_id, _previous, _proposed), do: :ok

  @impl true
  def write(_organization_id, _mission_id, _action, _id, _previous, _proposed, _options),
    do: {:error, :not_staged}

  @impl true
  def summary(_action, _previous, _proposed), do: "Commanding and telemetry switches"

  @impl true
  def runtime_impact(_action, _previous, _proposed), do: :none

  @impl true
  def holds(organization_id, mission_id, entries) do
    touched =
      entries
      |> Enum.filter(&(&1.kind == "spacecraft" and &1.op == :update))
      |> Enum.map(& &1.entity_id)
      |> Enum.uniq()

    with [_ | _] <- touched,
         true <- ConfigurationSettings.profile_framing_generations?(organization_id, mission_id),
         builder when builder != nil <-
           Application.get_env(:cadence_management, :configuration_generation) do
      impact = builder.switch_impact(organization_id, mission_id, touched)

      participant_items(organization_id, mission_id, impact.delta) ++
        Enum.map(impact.telemetry_off, &telemetry_off_item/1) ++
        Enum.map(impact.missing_inputs, &missing_inputs_item/1) ++
        not_installed_items(impact.not_installed)
    else
      _nothing -> []
    end
  end

  defp participant_items(organization_id, mission_id, delta) do
    organization_id
    |> ActivationParticipants.assess(mission_id, FleetDelta.only(delta, [:commanding_off]))
    |> Map.fetch!(:holds)
  end

  defp telemetry_off_item(%{id: id, name: name}),
    do:
      item(:telemetry_disabled, id, false, %{
        sentence:
          "After this is applied, telemetry from #{name} isn't decoded: no live values, " <>
            "alarms or new history until it's turned on again."
      })

  defp missing_inputs_item(%{id: id, name: name}),
    do:
      item(:telemetry_packet_inputs_required, id, true, %{
        sentence:
          "Telemetry can't be turned on for #{name}: its configuration doesn't name the " <>
            "packets to decode. Set its handled APIDs first."
      })

  @telemetry_app "telemetry_decom"

  defp not_installed_items([]), do: []

  defp not_installed_items([first | _] = spacecraft) do
    [
      item(:telemetry_app_not_installed, first.id, true, %{
        spacecraft_ids: Enum.map(spacecraft, & &1.id),
        details: %{app_key: @telemetry_app, app_name: app_name(@telemetry_app)},
        sentence:
          "Telemetry can't be turned on for #{who(spacecraft)}: the telemetry app isn't " <>
            "installed on #{if length(spacecraft) == 1, do: "it", else: "them"}. " <>
            "Install the app in Setup › Apps first."
      })
    ]
  end

  # ux U63: up to three named in full; more are counted (the console lists them under Show).
  defp who([one]), do: one.name
  defp who([a, b]), do: "#{a.name} and #{b.name}"
  defp who([a, b, c]), do: "#{a.name}, #{b.name} and #{c.name}"
  defp who(spacecraft), do: "#{length(spacecraft)} spacecraft"

  defp app_name(key) do
    case Registry.fetch(key) do
      {:ok, definition} -> definition.display_name
      {:error, _reason} -> nil
    end
  end

  defp item(reason, spacecraft_id, blocking, extra) do
    Map.merge(
      %{
        op_id: nil,
        change_id: nil,
        kind: "spacecraft",
        entity_id: spacecraft_id,
        reason: reason,
        spacecraft_ids: [spacecraft_id],
        blocking: blocking
      },
      extra
    )
  end
end
