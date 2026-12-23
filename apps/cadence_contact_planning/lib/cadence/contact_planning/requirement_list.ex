defmodule Cadence.ContactPlanning.RequirementList do
  @moduledoc """
  Contact requirement reads for the planning screens that no write path uses: the exact pinned
  versions a plan's demand reads (moved out of `ContactPlanning.ContactRequirements`, Z1-S5c;
  reads may read its rows).
  """

  import Ecto.Query

  alias Cadence.ContactPlanning.ContactRequirements.Contracts.ContactRequirementVersion
  alias Cadence.ContactPlanning.ContactRequirements.Store.ContactRequirementVersionRow

  alias Cadence.Platform.BulkLookup

  @rule_columns ~w(contact_requirement_id version spacecraft_id service_direction success_measure
                   minimum_duration_seconds minimum_data_volume_bytes contact_count max_gap_seconds
                   earliest_start latest_end)a

  @doc """
  The pinned requirement versions a plan's demand reads, as plain maps of the columns it uses
  (the rule in words, the spacecraft, the gap limit and window), keyed by `{requirement_id,
  version}`. Not the whole version: the constraint documents and the domain validation are not
  needed to count and word a plan's rules (QA-MS3c02: one row per spacecraft at 500 craft).
  """
  def fetch_rule_versions(org, mission, pins) do
    ContactRequirementVersionRow
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> select([r], map(r, ^@rule_columns))
    |> BulkLookup.by_version(:contact_requirement_id, pins)
    |> Map.new(&{{&1.contact_requirement_id, &1.version}, rule_atoms(&1)})
  end

  defp rule_atoms(rule) do
    %{
      rule
      | service_direction: known(ContactRequirementVersion.directions(), rule.service_direction),
        success_measure: known(ContactRequirementVersion.success_measures(), rule.success_measure)
    }
  end

  defp known(atoms, text), do: Enum.find(atoms, &(Atom.to_string(&1) == text))
end
