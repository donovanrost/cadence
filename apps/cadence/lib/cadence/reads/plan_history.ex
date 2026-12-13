defmodule Cadence.Reads.PlanHistory do
  @moduledoc """
  U69 A10 (fe-ops, parity ops (C)): a contact plan's versions and its full decision history,
  for the plan screen's version list and history panel. Open a version with plan detail's
  `?version=`.

    * `versions`, newest first: who cut it and why, its pass counts, its latest decision and
      whether it was submitted;
    * `decisions`, newest first, one entry per act across all rounds: a submit (note, unchanged,
      gap acknowledgements) or a decision (reason, acknowledged exceptions, the automation grant
      it was made under). Actors and the approval words match plan detail's `submission` and
      `approval`.

  At most #{200} versions and #{500} decisions (newest kept), `truncated` past either.
  """

  alias Cadence.Management.ContactPlanning, as: PlanRecords
  import Ecto.Query

  alias Cadence.Control.ContactPlanning
  alias Cadence.Management.ContactPlanning.Store.ContactPlanVersionRow
  alias Cadence.Management.SkippedPasses
  alias Cadence.Platform.Accounts.Contracts.ActorRef
  alias Cadence.Platform.Repo
  alias Cadence.Reads.{PlanApproval, RequirementLabels}

  @max_versions 200
  @max_decisions 500

  @spec load(binary(), binary(), binary()) :: {:ok, map()} | {:error, :plan_not_found}
  def load(org, mission, plan_id) do
    case PlanRecords.fetch_plan(org, mission, plan_id) do
      {:ok, _plan, latest} ->
        versions = list_versions(org, mission, plan_id)
        approvals = PlanRecords.list_plan_approvals(org, mission, plan_id)
        rounds = ContactPlanning.plan_submissions(org, mission, plan_id)
        shown_versions = Enum.take(versions, @max_versions)
        names = actor_names(org, shown_versions, rounds, approvals)

        decisions =
          org
          |> decisions_with_labels(mission, rounds, approvals, names)
          |> Enum.map(&with_skipped(&1, org, mission, plan_id))

        {:ok,
         %{
           plan_id: plan_id,
           latest_version: latest.version,
           versions: Enum.map(shown_versions, &version(&1, names, approvals, rounds)),
           decisions: Enum.take(decisions, @max_decisions),
           truncated: length(versions) > @max_versions or length(decisions) > @max_decisions
         }}

      {:error, _not_found} ->
        {:error, :plan_not_found}
    end
  end

  defp version(version, names, approvals, rounds) do
    latest = Enum.find(approvals, &(&1.contact_plan_version == version.version))

    %{
      version: version.version,
      created_at: version.created_at,
      created_by: creator(names, version.created_by),
      rationale: version.rationale,
      content_sha256: version.content_sha256,
      selected: length(version.selected_snapshot_ids || []),
      locked: length(version.locked_snapshot_ids || []),
      rejected: length(version.rejected_snapshot_ids || []),
      decision: latest && to_string(latest.decision),
      submitted: Enum.any?(rounds, &(&1.contact_plan_version == version.version))
    }
  end

  # ux U73: each acknowledgement and exception names its requirement and spacecraft.
  defp decisions_with_labels(org, mission, rounds, approvals, names) do
    decisions = decisions(rounds, approvals, names)

    refs =
      Enum.flat_map(decisions, fn d ->
        Enum.map(d.acknowledgements, &{&1.requirement_id, nil}) ++
          Enum.map(d.exceptions, &{&1.requirement_id, &1.requirement_version})
      end)
      |> Enum.reject(fn {id, _version} -> is_nil(id) end)

    labels = RequirementLabels.load(org, mission, refs)

    Enum.map(decisions, fn d ->
      %{
        d
        | acknowledgements:
            Enum.map(d.acknowledgements, &label(&1, labels, {&1.requirement_id, nil})),
          exceptions:
            Enum.map(
              d.exceptions,
              &label(&1, labels, {&1.requirement_id, &1.requirement_version})
            )
      }
    end)
  end

  defp label(item, labels, ref) do
    found = Map.get(labels, ref)

    Map.merge(item, %{
      requirement_label: found && found.name,
      spacecraft: found && found.spacecraft,
      requirement_window: found && found.window
    })
  end

  defp actor_names(org, versions, rounds, approvals),
    do:
      ActorRef.names(
        org,
        Enum.map(versions, & &1.created_by) ++
          Enum.map(rounds, & &1.actor_document) ++ Enum.map(approvals, &approval_document/1)
      )

  # The decision's own actor columns say who; ActorRef never reads a stored name.
  defp approval_document(approval),
    do: %{"kind" => to_string(approval.actor_kind), "id" => approval.actor_id}

  defp decisions(rounds, approvals, names) do
    round_of = Map.new(rounds, &{&1.contact_plan_version, &1.round})

    submits =
      Enum.map(rounds, fn round ->
        %{
          kind: "submitted",
          version: round.contact_plan_version,
          round: round.round,
          actor: actor(round.actor_document, names),
          at: round.submitted_at,
          text: round.note,
          unchanged: round.unchanged,
          acknowledgements:
            Enum.map(
              round.acknowledgements_document || [],
              &%{requirement_id: &1["requirement_id"], reason: &1["reason"]}
            ),
          exceptions: [],
          automation_grant_id: nil,
          skipped: nil
        }
      end)

    decided =
      Enum.map(approvals, fn approval ->
        view = PlanApproval.view(approval)

        %{
          kind: to_string(approval.decision),
          version: approval.contact_plan_version,
          round: Map.get(round_of, approval.contact_plan_version),
          actor: actor(approval_document(approval), names),
          at: view.at,
          text: view.reason,
          unchanged: nil,
          acknowledgements: [],
          exceptions: view.exceptions,
          automation_grant_id: approval.automation_grant_id,
          # #273: what this decision recorded as skipped; described in load/3.
          skipped: approval.skipped
        }
      end)

    Enum.sort_by(submits ++ decided, &DateTime.to_unix(&1.at, :microsecond), :desc)
  end

  # #273: an approval's recorded skipped passes in the console's shape (null when none). Never
  # recomputed: the ids are what the decision recorded.
  defp with_skipped(
         %{kind: "approved", skipped: [_ | _] = skipped} = decision,
         org,
         mission,
         plan
       ),
       do: %{
         decision
         | skipped: SkippedPasses.describe(org, mission, plan, decision.version, skipped)
       }

  defp with_skipped(decision, _org, _mission, _plan), do: %{decision | skipped: nil}

  defp actor(%{} = doc, names), do: ActorRef.document(doc, names)
  defp actor(_none, _names), do: nil

  # A version's `created_by` is an actor id: a person, a service identity, or Cadence's planner.
  defp creator(_org_people, nil), do: nil

  # As plan detail's `created_by`: an automatic run's id reads as Cadence itself.
  defp creator(_org_people, "cadence" <> _ = id), do: %{kind: "system", id: id, name: "Cadence"}
  defp creator(_org_people, "system" <> _ = id), do: %{kind: "system", id: id, name: "Cadence"}

  defp creator(names, id) do
    case ActorRef.ref(id, names) do
      %{kind: "user"} = actor -> actor
      %{kind: "service", id: ^id} = actor -> %{actor | kind: "service_identity"}
      _unidentified -> %{kind: "system", id: nil, name: nil}
    end
  end

  # Moved here from the plan store (Z1-S5c): only this screen asks, and Reads may read plan rows.
  defp list_versions(organization_id, mission_id, plan_id) do
    ContactPlanVersionRow
    |> where(
      [version],
      version.organization_id == ^organization_id and version.mission_id == ^mission_id and
        version.contact_plan_id == ^plan_id
    )
    |> order_by([version], desc: version.version)
    |> Repo.all()
    |> Enum.map(&ContactPlanVersionRow.to_domain/1)
  end
end
