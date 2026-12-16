defmodule Cadence.Management.PassPredictionJobs.SpacecraftArchiveListener do
  @moduledoc """
  Ground network's reaction to an archive: the archived spacecraft's future predicted passes go
  (#891), so a pass-prediction run is staged for them in the archive's transaction. Registered
  with `config :cadence_management, :spacecraft_archive_listeners`.
  """

  @behaviour Cadence.Management.Spacecraft.Contracts.ArchiveListener

  alias Cadence.Management.PassPredictionJobs

  @impl true
  def spacecraft_archived(organization_id, mission_id, spacecraft_ids) do
    {:ok, _job} = PassPredictionJobs.stage_spacecraft(organization_id, mission_id, spacecraft_ids)
    :ok
  end
end
