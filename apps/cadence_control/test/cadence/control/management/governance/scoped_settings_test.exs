defmodule Cadence.Management.Governance.ScopedSettingsTest do
  use Cadence.DataCase, async: false
  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Control.ActivationGenerations
  alias Cadence.Management.ActivationPolicy
  alias Cadence.Management.Activations
  alias Cadence.Management.Governance
  alias Cadence.Management.PassReviewSettings
  alias Cadence.Management.Settings.PassReviewSection
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.{ScopedReadUpdates, ScopedSettings}

  setup do
    org = "settings-org-#{System.unique_integer([:positive])}"
    mission = "settings-mission-#{System.unique_integer([:positive])}"
    other = mission <> "-other"
    persist_mission_scope(org, mission)
    persist_mission_scope(org, other)

    %{
      org: org,
      mission: mission,
      other: other,
      scope: member(org, "maya"),
      reviewer: member(org, "eli"),
      # Changing the approval setting needs an organization admin (#233); approving doesn't.
      admin: %{member(org, "ada") | capabilities: MapSet.new([:organization_admin])}
    }
  end

  test "organization defaults, mission overrides, enforcement, and reset keep separate revisions",
       c do
    save_policy(c.admin, nil, "independent", true)
    save_policy(c.admin, c.mission, "direct")
    assert ActivationPolicy.load(c.org, c.mission).source == "overridden"
    assert ActivationPolicy.load(c.org, c.other).source == "inherited"
    save_policy(c.admin, nil, "independent", false)
    enforced = ActivationPolicy.load(c.org, c.mission)
    assert enforced.source == "enforced"
    assert enforced.saved == %{"approval_requirement" => "direct"}
    assert enforced.effective == %{"approval_requirement" => "independent"}

    assert {:error, :settings_enforced_by_organization} =
             ActivationPolicy.save(c.admin, c.mission, enforced.token, %{"value" => nil})

    save_policy(c.admin, nil, "independent", true)
    restored = ActivationPolicy.load(c.org, c.mission)
    assert restored.effective == %{"approval_requirement" => "direct"}
    assert {:ok, _} = ActivationPolicy.save(c.admin, c.mission, restored.token, %{"value" => nil})
    assert ActivationPolicy.load(c.org, c.mission).source == "inherited"
  end

  test "stale writes and tokens from another mission cannot overwrite settings", c do
    before = ActivationPolicy.load(c.org, c.mission)
    save_policy(c.admin, nil, "independent", true)

    assert {:error, :settings_changed} =
             ActivationPolicy.save(c.admin, c.mission, before.token, %{
               "value" => %{"approval_requirement" => "direct"}
             })

    other = ActivationPolicy.load(c.org, c.other)

    assert {:error, :settings_changed} =
             ActivationPolicy.save(c.admin, c.mission, other.token, %{"value" => nil})
  end

  test "an ordinary member can't change the approval setting; revoked or foreign scopes are refused",
       c do
    assert MapSet.size(c.scope.capabilities) == 0
    current = ActivationPolicy.load(c.org, c.mission)

    assert {:error, :approval_policy_change_requires_organization_admin} =
             ActivationPolicy.save(c.scope, c.mission, current.token, %{
               "value" => %{"approval_requirement" => "direct"}
             })

    save_policy(c.admin, c.mission, "direct")
    current = ActivationPolicy.load(c.org, c.mission)

    revoked = %{
      c.scope
      | organization_membership: %{c.scope.organization_membership | lifecycle_state: :revoked}
    }

    assert {:error, :forbidden} =
             ActivationPolicy.save(revoked, c.mission, current.token, %{"value" => nil})

    assert {:error, :scope_mismatch} =
             ActivationPolicy.save(%{c.scope | mission_id: c.other}, c.mission, current.token, %{
               "value" => nil
             })

    # L4: the policy refuses a mission that isn't the scope's organization's before any query
    # (a nonexistent mission is refused the same way, so it reveals nothing).
    assert {:error, :scope_mismatch} =
             ActivationPolicy.save(member("other-org", "other"), c.mission, current.token, %{
               "value" => nil
             })
  end

  test "sections own validation and saving Pass review does not change Governance", c do
    governance = ActivationPolicy.load(c.org, c.mission)
    pass_review = PassReviewSettings.load(c.org, c.mission)

    assert {:ok, revision} =
             PassReviewSection.save(c.scope, c.mission, pass_review.token, %{
               "value" => %{"pass_realized_threshold" => 0.9}
             })

    assert ActivationPolicy.load(c.org, c.mission) == governance
    assert PassReviewSettings.load(c.org, c.mission).effective["pass_realized_threshold"] == 0.9

    assert [%{id: id, actor_id: "maya", version: 1}] =
             ScopedSettings.history(c.org, c.mission, "cadence.pass_review")

    assert id == revision.revision_id

    assert {:error, :invalid_settings} =
             ActivationPolicy.save(c.admin, c.mission, governance.token, %{
               "value" => %{"approval_requirement" => "skip_validation"}
             })

    assert {:error, :invalid_settings} =
             ActivationPolicy.save(c.admin, c.mission, governance.token, %{
               "value" => nil,
               "organization_id" => "other-org"
             })
  end

  test "independent review accepts another ordinary member and forbids self approval", c do
    save_policy(c.admin, nil, "independent", true)
    request = request(c)

    assert {:error, :activation_self_approval_forbidden} =
             Activations.approve(c.scope, request.activation_request_id, "Reviewed")

    assert {:ok, _, _, _} =
             Activations.approve(c.reviewer, request.activation_request_id, "Reviewed")
  end

  test "relaxing settings invalidates a pending review without approving it", c do
    save_policy(c.admin, nil, "independent", true)
    request = request(c)
    save_policy(c.admin, c.mission, "direct")

    assert {:error, :activation_policy_changed} =
             Activations.approve(c.reviewer, request.activation_request_id, "Reviewed")

    assert {:ok, %{state: :approval_pending}} =
             Activations.fetch(c.scope, request.activation_request_id)

    assert request(c).state == :approved
  end

  test "a changed policy blocks an already approved handoff before recording an activation", c do
    save_policy(c.admin, nil, "independent", true)
    request = request(c)

    assert {:ok, _, _, _} =
             Activations.approve(c.reviewer, request.activation_request_id, "Reviewed")

    save_policy(c.admin, c.mission, "direct")

    assert {:error, :activation_policy_changed} =
             ActivationGenerations.record_binding_set_activation(
               c.org,
               c.mission,
               request.binding_set_id,
               request.binding_set_version,
               activation_request_id: request.activation_request_id,
               binding_set_content_sha256: request.binding_set_content_sha256
             )

    assert ActivationGenerations.list_activations(c.org, c.mission) == []
  end

  test "only committed settings publish scoped updates", c do
    :ok = ScopedReadUpdates.subscribe(:settings_changed, c.org, c.mission)
    save_policy(c.admin, c.mission, "direct")
    assert_receive {:settings_changed, org, mission}
    assert {org, mission} == {c.org, c.mission}
    current = ActivationPolicy.load(c.org, c.mission)

    assert {:error, :rolled_back} =
             ScopedSettings.with_lock(c.org, ActivationPolicy.section_id(), fn ->
               assert {:ok, _} =
                        ActivationPolicy.save(c.admin, c.mission, current.token, %{"value" => nil})

               {:error, :rolled_back}
             end)

    refute_receive {:settings_changed, _, _}
    assert ActivationPolicy.load(c.org, c.mission).token == current.token
  end

  defp save_policy(scope, mission, requirement, allowed \\ true) do
    input = %{"value" => %{"approval_requirement" => requirement}}
    input = if is_nil(mission), do: Map.put(input, "allow_override", allowed), else: input
    current = ActivationPolicy.load(scope.organization_id, mission)
    assert {:ok, _} = ActivationPolicy.save(scope, mission, current.token, input)
  end

  defp request(c) do
    binding =
      BindingSet.new(%{
        organization_id: c.org,
        mission_id: c.mission,
        binding_set_id: "basis-#{System.unique_integer([:positive])}",
        version: 1
      })

    {:ok, _} = Governance.persist_binding_set(c.org, binding)
    assert {:ok, request} = Activations.request(c.scope, c.mission, binding.binding_set_id, 1)
    request
  end

  defp member(org, id) do
    Scope.new(%{
      user: User.new(%{user_id: id, email: id <> "@example.test", display_name: id}),
      organization_id: org,
      organization_membership: OrganizationMembership.new(%{organization_id: org, user_id: id})
    })
  end
end
