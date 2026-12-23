defmodule Cadence.Workspace.EventLog.Context do
  @moduledoc """
  The names a Timeline page's sentences use (`Cadence.Workspace.EventLog`): spacecraft always, and
  people, dashboards and stations only when the page's entries mention them.
  """

  alias Cadence.Fleet.Directory
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.Platform.Accounts
  alias Cadence.Workspace.DashboardDefinitions
  alias Cadence.Workspace.EventSentences

  # Names the sentences use: spacecraft always, people and dashboards only when the page has them.
  @spec load(binary(), binary(), list()) :: map()
  def load(organization_id, mission_id, entries) do
    # #472 (#146 C1): a person is named only while an active member of this organization,
    # checked now; anyone else has no entry, and the sentence drops "by" (ux U25).
    users =
      Accounts.member_display_names(
        organization_id,
        entries |> Enum.map(&EventSentences.actor_id(&1.actor)) |> Enum.reject(&is_nil/1)
      )

    dashboards =
      if Enum.any?(entries, &String.starts_with?(to_string(&1.kind), "dashboard_")),
        do:
          organization_id
          |> DashboardDefinitions.list_summaries(mission_id)
          |> Map.new(&{&1.dashboard_id, &1.name}),
        else: %{}

    # ux U81 §2: a contact_scid_mismatch title names the pass's station by its code.
    stations =
      if Enum.any?(entries, &(to_string(&1.kind) == "contact_scid_mismatch")),
        do: GroundStations.station_ref_index(organization_id, mission_id),
        else: %{}

    %{
      spacecraft: spacecraft_names(organization_id, mission_id, entries),
      users: users,
      # #488: every actor on the page (people, services, Cadence) through ActorRef, once.
      actors: Accounts.actor_names(organization_id, Enum.map(entries, &actor_document(&1.actor))),
      dashboards: dashboards,
      stations: stations
    }
  end

  defp actor_document(%{"value" => value}), do: value
  defp actor_document(value), do: value

  # Only the page's own spacecraft, by id from the fleet directory view, never the roster.
  # Archived craft keep their name (L22): their past events still name them, and a Timeline row
  # never goes out with a known craft unnamed.
  defp spacecraft_names(organization_id, mission_id, entries) do
    ids = entries |> Enum.map(& &1.spacecraft_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    {:ok, refs} = Directory.spacecraft_by_ids(organization_id, mission_id, ids)
    Map.new(refs, fn {id, ref} -> {id, {ref.display_name, ref.scid}} end)
  end
end
