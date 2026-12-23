defmodule Cadence.History.ChangeRows do
  @moduledoc """
  Provider changes to booked passes: for a pass the provider moved (`contacts.provider_changes` of the
  profile), the reservation change the product records (revision 1 to 2, the changed fields, its
  classification and decision) and, when a person decided, the approval.

  The classification mix and the share of approvals that approve come from `reservation_changes` in the
  profile. A change is always decided: every moved pass has ended by the end of the history, so an
  undecided one would read as `expired_undecided`, which the product's sweep writes, not this recipe.
  """

  alias Cadence.History.{ContactRows, Context, Doc, Hash, Profile}

  @doc "The change and approval rows of one pass (empty rows when the provider did not move it)."
  @spec rows(Profile.t(), Context.t(), map()) :: %{binary() => [map()]}
  def rows(%Profile{} = profile, %Context{} = ctx, pass) do
    if pass.moved do
      change = change(profile, ctx, pass)

      %{
        "contacts.provider_reservation_changes" => [change.row],
        "contacts.provider_change_approvals" => change.approvals
      }
    else
      %{"contacts.provider_reservation_changes" => [], "contacts.provider_change_approvals" => []}
    end
  end

  @doc "The id of the change a moved pass has (the provider event and the evidence refer to it)."
  @spec change_id(Profile.t(), map()) :: binary()
  def change_id(%Profile{seed: seed}, pass), do: Hash.id("provider_change", seed, [pass.key])

  defp change(profile, ctx, pass) do
    seed = profile.seed
    ids = ContactRows.ids(profile, pass)
    mix = Profile.get(profile, ["reservation_changes", "classification"])

    class =
      mix |> Hash.pick(Hash.unit(seed, [:change_class, pass.key])) |> String.to_existing_atom()

    shift = 60 + Hash.below(seed, [:change_shift, pass.key], 240)

    observed =
      NaiveDateTime.add(
        pass.planned_aos,
        -3_600 - Hash.below(seed, [:observed, pass.key], 3_600),
        :second
      )

    before = %{
      "starts_at" => NaiveDateTime.add(pass.planned_aos, -shift, :second),
      "ends_at" => NaiveDateTime.add(pass.planned_los, -shift, :second),
      "status" => "confirmed"
    }

    current = %{
      "starts_at" => pass.planned_aos,
      "ends_at" => pass.planned_los,
      "status" => "confirmed"
    }

    id = change_id(profile, pass)
    hash = :crypto.hash(:sha256, id) |> Base.encode16(case: :lower)

    approver =
      Enum.at(ctx.operators, Hash.below(seed, [:change_actor, pass.key], length(ctx.operators)))

    {state, decided_by, decided_at, approval} = decision(profile, class, pass, observed, approver)

    row = %{
      provider_reservation_change_id: id,
      organization_id: ctx.organization_id,
      mission_id: ctx.mission_id,
      provider_reservation_id: ids.reservation,
      provider_account_id: ctx.provider_account_id,
      provider_account_version: ctx.provider_account_version,
      provider_revision: 2,
      from_provider_revision: 1,
      change_identity: Hash.id("change_identity", seed, [pass.key]),
      proposal_hash: hash,
      before_snapshot_document: Doc.wrap(before),
      after_snapshot_document: Doc.wrap(current),
      changed_fields_document:
        Doc.wrap(%{
          "starts_at" => %{"before" => before["starts_at"], "after" => current["starts_at"]},
          "ends_at" => %{"before" => before["ends_at"], "after" => current["ends_at"]}
        }),
      classification: Atom.to_string(class),
      lifecycle_state: state,
      policy_version: 1,
      policy_document: Doc.wrap(%{"policy" => "aged"}),
      decision_document: Doc.wrap(%{"decision" => state, "aged" => true}),
      actionable: class in [:approval_required, :acknowledgment_required],
      already_effective: class != :approval_required,
      deadline_at:
        if(class == :approval_required, do: NaiveDateTime.add(observed, 1_800, :second)),
      provider_evidence_id: Hash.id("provider_evidence", seed, [pass.key, :revised]),
      decided_at: decided_at,
      decided_by: decided_by,
      inserted_at: observed,
      updated_at: decided_at || observed
    }

    approvals =
      case approval do
        nil ->
          []

        decision ->
          [
            %{
              provider_change_approval_id: Hash.id("provider_change_approval", seed, [pass.key]),
              organization_id: ctx.organization_id,
              mission_id: ctx.mission_id,
              provider_reservation_change_id: id,
              decision: decision,
              proposal_hash: hash,
              policy_version: 1,
              reason: "#{decision} in review",
              actor_user_id: approver["id"],
              actor_document:
                Doc.wrap(%{"kind" => "user", "id" => approver["id"], "name" => approver["name"]}),
              decided_at: decided_at,
              inserted_at: decided_at
            }
          ]
      end

    %{row: row, approvals: approvals}
  end

  defp decision(profile, class, pass, observed, approver) do
    seed = profile.seed

    later =
      NaiveDateTime.add(observed, 300 + Hash.below(seed, [:decided, pass.key], 900), :second)

    case class do
      :policy_accept ->
        {"policy_accepted", "system", later, nil}

      :observation ->
        {"observed", nil, nil, nil}

      :acknowledgment_required ->
        {"acknowledged", approver["id"], later, "acknowledged"}

      :approval_required ->
        approves =
          Hash.unit(seed, [:approves, pass.key]) <
            Profile.get(profile, ["reservation_changes", "approved_share"])

        if approves,
          do: {"approved", approver["id"], later, "approved"},
          else: {"rejected", approver["id"], later, "rejected"}
    end
  end
end
