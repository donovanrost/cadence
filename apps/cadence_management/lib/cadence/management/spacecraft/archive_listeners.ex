defmodule Cadence.Management.Spacecraft.ArchiveListeners do
  @moduledoc """
  Fan-out of "these spacecraft were archived" to the registered listeners
  (`Cadence.Management.Spacecraft.Contracts.ArchiveListener`), configured with
  `config :cadence_management, :spacecraft_archive_listeners, [Module, ...]`. Called by the
  spacecraft store inside the archive, in registration order.
  """

  @spec archived(String.t(), String.t(), [String.t()]) :: :ok
  def archived(organization_id, mission_id, spacecraft_ids) do
    for listener <- Application.get_env(:cadence_management, :spacecraft_archive_listeners, []) do
      :ok = listener.spacecraft_archived(organization_id, mission_id, spacecraft_ids)
    end

    :ok
  end
end
