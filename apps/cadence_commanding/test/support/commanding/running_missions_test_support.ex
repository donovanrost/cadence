# planes:home commanding
# It calls Telemetry's runtime support and stops Contacts' settlers, which only Commanding sees together.
defmodule Cadence.RunningMissionsTestSupport do
  @moduledoc false
  # The runtime preparation of the tests that run missions and contact settlers: stop them, then the
  # mission runtime's (`Cadence.RuntimeTestSupport`). The tests pass it as `support:` to the runtime
  # cases. It sits in the first area app that sees Fleet, Contacts and Telemetry's runtime support.

  alias Cadence.Contacts.Settlement.ContactSettler
  alias Cadence.Fleet.MissionControl, as: ControlMissions
  alias Cadence.RuntimeTestSupport

  def prepare_default_runtime do
    Cadence.DataCase.ensure_started!()
    stop_control_missions()
    RuntimeTestSupport.prepare_default_runtime()
  end

  def cleanup_default_runtime do
    stop_control_missions()
    stop_default_contact_settlers()
    RuntimeTestSupport.cleanup_default_runtime()
  end

  defp stop_control_missions do
    ControlMissions.running_mission_ids()
    |> Enum.each(&ControlMissions.stop/1)
  end

  defp stop_default_contact_settlers do
    case GenServer.whereis(ContactSettler.supervisor_name()) do
      nil ->
        :ok

      supervisor ->
        supervisor
        |> DynamicSupervisor.which_children()
        |> Enum.each(&terminate_settler_child(supervisor, &1))
    end
  end

  defp terminate_settler_child(supervisor, {_, child, _, _}) when is_pid(child) do
    # A settler may finish between the snapshot and termination.
    case DynamicSupervisor.terminate_child(supervisor, child) do
      :ok -> :ok
      {:error, :not_found} -> :ok
    end
  end

  defp terminate_settler_child(_supervisor, _not_running), do: :ok
end
