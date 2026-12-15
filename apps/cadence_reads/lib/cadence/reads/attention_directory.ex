defmodule Cadence.Reads.AttentionDirectory do
  @moduledoc """
  The attention directory (`Cadence.Platform.Attention.Contracts.Directory`): spacecraft ids to
  `%{id, name, scid}`, archived craft included, in one batched read of the spacecraft store.

  A stand-in for the fleet directory (ADR-026 section 4, S6), which repoints
  `config :cadence_platform, :attention_directory` at itself. The queue's fleet members (plane,
  freshness) come from `Cadence.Reads.FleetStatus`, not from here.
  """

  @behaviour Cadence.Platform.Attention.Contracts.Directory

  alias Cadence.Management.Spacecraft

  @impl true
  def names(org, mission, ids) do
    case Spacecraft.fetch_spacecrafts_in_batches(org, mission, ids) do
      {:ok, found} ->
        Map.new(found, fn {id, craft} ->
          {id, %{id: id, name: craft.display_name, scid: craft.scid}}
        end)

      {:error, _reason} ->
        %{}
    end
  end
end
