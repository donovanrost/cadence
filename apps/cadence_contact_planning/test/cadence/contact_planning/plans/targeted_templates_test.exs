defmodule Cadence.ContactPlanning.Plans.TargetedTemplatesTest do
  @moduledoc "CP3: templates that target a profile, a plane or a list (DECISIONS #37)."
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope

  alias Cadence.ContactPlanning.ContactRequirements.{
    ContactRequirements,
    ContactRequirementTemplates,
    PlanningTemplates,
    TemplateSupersession,
    TemplateTargets
  }

  alias Cadence.ContactPlanning.PlanningSetup

  alias Cadence.Fleet.Spacecraft

  @organization_id "org-targeted-templates"
  @mission_id "mission-targeted-templates"
  @now ~U[2026-07-17 00:00:00.000000Z]

  setup do
    %{organization: organization} = persist_mission_scope(@organization_id, @mission_id)

    for {id, plane} <- [{"sc-a", 1}, {"sc-b", 1}, {"sc-c", 2}] do
      craft =
        Spacecraft.new(%{
          spacecraft_id: id,
          mission_id: @mission_id,
          display_name: "Craft #{id}",
          metadata: %{"plane" => plane}
        })

      {:ok, _} = SpacecraftStore.persist_spacecraft(@organization_id, craft)
    end

    %{scope: scope(organization)}
  end

  describe "TemplateTargets (pure)" do
    test "normalizes each kind and rejects what would silently target nobody" do
      assert {:ok, %{"kind" => "plane", "plane" => 3}} =
               TemplateTargets.normalize(%{kind: "plane", plane: 3})

      assert {:error, _} = TemplateTargets.normalize(%{"kind" => "plane", "plane" => "3"})
      assert {:error, _} = TemplateTargets.normalize(%{"kind" => "plane"})
      assert {:error, _} = TemplateTargets.normalize(%{"kind" => "profile"})

      assert {:error, _} =
               TemplateTargets.normalize(%{"kind" => "spacecraft_ids", "spacecraft_ids" => []})

      assert {:error, _} =
               TemplateTargets.normalize(%{
                 "kind" => "spacecraft_ids",
                 "spacecraft_ids" => ["a", "a"]
               })

      assert {:error, _} =
               TemplateTargets.normalize(%{
                 "kind" => "spacecraft_ids",
                 "spacecraft_ids" => ["a"],
                 "exclude_spacecraft_ids" => ["b"]
               })

      assert {:error, _} = TemplateTargets.normalize(%{"kind" => "fleet"})
    end
  end

  describe "TemplateTargets.Reads (SQL, DEC-R76-2)" do
    setup do
      for {id, type, metadata} <- [
            {"sc-p1", "p1", %{"plane" => 1}},
            {"sc-p2", "p1", %{"plane" => "1"}},
            {"sc-w", "p2", %{"plane" => 1.0}},
            {"sc-n", nil, %{}}
          ] do
        craft =
          Spacecraft.new(%{
            spacecraft_id: id,
            mission_id: @mission_id,
            display_name: id,
            spacecraft_type_id: type,
            spacecraft_type_version: if(type, do: 1),
            metadata: metadata
          })

        {:ok, _} = SpacecraftStore.persist_spacecraft(@organization_id, craft)
      end

      :ok
    end

    defp resolve(target), do: TemplateTargets.resolve(@organization_id, @mission_id, target)

    test "resolves by profile pin, integer plane and list, minus excludes, sorted" do
      assert resolve(%{"kind" => "profile", "spacecraft_type_id" => "p1"}) == ["sc-p1", "sc-p2"]

      # The integer rule: a whole number or a string of digits counts, a float does not.
      assert resolve(%{"kind" => "plane", "plane" => 1}) ==
               ["sc-a", "sc-b", "sc-p1", "sc-p2"]

      assert resolve(%{"kind" => "plane", "plane" => 2}) == ["sc-c"]

      assert resolve(%{
               "kind" => "profile",
               "spacecraft_type_id" => "p1",
               "exclude_spacecraft_ids" => ["sc-p2", "sc-c"]
             }) == ["sc-p1"]

      assert resolve(%{"kind" => "spacecraft_ids", "spacecraft_ids" => ["sc-c", "sc-a", "ghost"]}) ==
               ["sc-a", "sc-c"]
    end

    test "counts, outside exclusions, coverage, membership and unknown ids agree with ids" do
      alias Cadence.ContactPlanning.ContactRequirements.TemplateTargets.Reads

      targets = [
        {"profile",
         %{
           "kind" => "profile",
           "spacecraft_type_id" => "p1",
           "exclude_spacecraft_ids" => ["sc-p2", "sc-c"]
         }},
        {"plane", %{"kind" => "plane", "plane" => 2}},
        {"none", %{"kind" => "profile", "spacecraft_type_id" => "nope"}}
      ]

      assert %{
               "profile" => %{count: 1, outside: ["sc-c"]},
               "plane" => %{count: 1, outside: []},
               "none" => %{count: 0, outside: []}
             } = Reads.counts(@organization_id, @mission_id, targets)

      assert %{"profile" => ["sc-p1"], "plane" => ["sc-c"], "none" => []} ==
               Reads.ids(@organization_id, @mission_id, targets)

      assert %{total: 7, covered: 2, uncovered: uncovered} =
               Reads.coverage(@organization_id, @mission_id, targets)

      assert Enum.sort(uncovered) == [{nil, 3}, {"p1", 1}, {"p2", 1}]

      assert MapSet.new([{"profile", "sc-p1"}, {"plane", "sc-c"}]) ==
               Reads.among(@organization_id, @mission_id, targets, [
                 {"profile", "sc-p1"},
                 {"profile", "sc-p2"},
                 {"plane", "sc-c"},
                 {"plane", "sc-a"},
                 {"none", "sc-a"}
               ])

      assert Reads.unknown_ids(@organization_id, @mission_id, ["sc-a", "z", "y"]) == ["z", "y"]
    end
  end

  describe "targets read in SQL" do
    test "the template list counts each template's targets in one statement", c do
      for target <- [
            %{"kind" => "plane", "plane" => 1},
            %{"kind" => "plane", "plane" => 2},
            %{"kind" => "spacecraft_ids", "spacecraft_ids" => ["sc-a", "sc-c"]}
          ] do
        assert {:ok, _template, _version} =
                 ContactRequirementTemplates.create(c.scope, @mission_id, attrs(target),
                   now: @now
                 )
      end

      rows = PlanningTemplates.list(@organization_id, @mission_id)

      assert Enum.sort(Enum.map(rows, & &1.applies_to_count)) == [1, 2, 2]

      for row <- rows do
        assert row.applies_to_count ==
                 length(TemplateTargets.resolve(@organization_id, @mission_id, row.target))
      end
    end

    test "setup counts active requirements and templates in SQL", c do
      requirement = fn craft ->
        ContactRequirements.create(
          c.scope,
          @mission_id,
          %{
            spacecraft_id: craft,
            service_direction: :downlink,
            contact_intent: "payload_downlink",
            earliest_start: DateTime.add(@now, 3_600, :second),
            latest_end: DateTime.add(@now, 28_800, :second),
            success_measure: :minimum_duration,
            minimum_duration_seconds: 600,
            contact_count: 2,
            priority: :high,
            rationale: "Count"
          },
          now: @now
        )
      end

      assert {:ok, _first, _version} = requirement.("sc-a")
      assert {:ok, second, version} = requirement.("sc-b")
      assert {:ok, _third, _version} = requirement.("sc-c")

      assert {:ok, _canceled} =
               ContactRequirements.cancel(
                 c.scope,
                 @mission_id,
                 second.contact_requirement_id,
                 version.version,
                 "No longer needed",
                 now: @now
               )

      assert {:ok, _template, _version} =
               ContactRequirementTemplates.create(
                 c.scope,
                 @mission_id,
                 attrs(%{"kind" => "plane", "plane" => 1}),
                 now: @now
               )

      active = ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :active)
      assert length(active) == 2

      assert %{requirements: 2, templates: 1} =
               PlanningSetup.setup(@organization_id, @mission_id)

      assert ContactRequirements.count(@organization_id, @mission_id, lifecycle_state: :active) ==
               2

      assert ContactRequirements.count(@organization_id, @mission_id) == 3
    end

    test "day demand reads the requirements overlapping the days", c do
      day = DateTime.to_date(DateTime.add(@now, 3_600, :second))

      assert {:ok, _requirement, _version} =
               ContactRequirements.create(
                 c.scope,
                 @mission_id,
                 %{
                   spacecraft_id: "sc-a",
                   service_direction: :downlink,
                   contact_intent: "payload_downlink",
                   earliest_start: DateTime.add(@now, 3_600, :second),
                   latest_end: DateTime.add(@now, 7_200, :second),
                   success_measure: :minimum_duration,
                   minimum_duration_seconds: 60,
                   contact_count: 3,
                   priority: :high,
                   rationale: "Demand"
                 },
                 now: @now
               )

      demand = PlanningSetup.demand_days(@organization_id, @mission_id, [day, Date.add(day, 5)])

      assert %{contacts_needed: 3, spacecraft_with_rules: 1, spacecraft_total: 3, without_rule: 2} =
               demand[day]

      assert demand[day].first_window_at == DateTime.add(@now, 3_600, :second)

      assert %{contacts_needed: 0, spacecraft_with_rules: 0, first_window_at: nil} =
               demand[Date.add(day, 5)]
    end
  end

  test "day demand counts a template's occurrences once, materialized or not", c do
    {:ok, template, _version} =
      ContactRequirementTemplates.create(
        c.scope,
        @mission_id,
        attrs(%{"kind" => "plane", "plane" => 1}),
        now: @now
      )

    # A day ahead (catch-up never reaches back past its lookback).
    midnight = DateTime.new!(Date.add(Date.utc_today(), 3), ~T[00:00:00], "Etc/UTC")
    day = DateTime.to_date(midnight)

    # The catch-up policy keeps 10 occurrences a run, for the two craft of plane 1.
    assert %{contacts_needed: 20, spacecraft_with_rules: 2, spacecraft_total: 3, without_rule: 1} =
             before = PlanningSetup.demand_days(@organization_id, @mission_id, [day])[day]

    assert {:ok, results} = materialize(c, template, midnight)
    assert length(results) == 4

    # The four made requirements count as themselves, not twice; the first window now opens at
    # the first requirement's window (00:10), not at the occurrence.
    after_run = PlanningSetup.demand_days(@organization_id, @mission_id, [day])[day]
    assert Map.delete(after_run, :first_window_at) == Map.delete(before, :first_window_at)
    assert before.first_window_at == midnight

    assert DateTime.compare(after_run.first_window_at, DateTime.add(midnight, 600, :second)) ==
             :eq
  end

  test "a plane template fans out per targeted spacecraft, once each", c do
    {:ok, template, version} =
      ContactRequirementTemplates.create(
        c.scope,
        @mission_id,
        attrs(%{"kind" => "plane", "plane" => 1}),
        now: @now
      )

    assert version.name == "Plane 1 downlinks"
    assert version.spacecraft_id == nil

    {:ok, results} = materialize(c, template, @now)

    # Two occurrences in the hour window × sc-a and sc-b.
    assert length(results) == 4

    assert results
           |> Enum.map(& &1.requirement_version.spacecraft_id)
           |> Enum.uniq()
           |> Enum.sort() ==
             ["sc-a", "sc-b"]

    {:ok, again} = materialize(c, template, @now)
    assert Enum.all?(again, &(&1.status == :existing))
  end

  test "targets are validated against the mission", c do
    assert {:error, {:template_target_unknown_spacecraft, ["ghost"]}} =
             ContactRequirementTemplates.create(
               c.scope,
               @mission_id,
               attrs(%{"kind" => "spacecraft_ids", "spacecraft_ids" => ["sc-a", "ghost"]})
             )

    assert {:error, :template_target_profile_not_found} =
             ContactRequirementTemplates.create(
               c.scope,
               @mission_id,
               attrs(%{"kind" => "profile", "spacecraft_type_id" => "nope"})
             )

    assert {:error, {:invalid_contact_requirement_template, _}} =
             ContactRequirementTemplates.create(
               c.scope,
               @mission_id,
               attrs(%{"kind" => "plane", "plane" => 0})
             )
  end

  test "fan-out over the cap fails instead of truncating", c do
    previous = Application.get_env(:cadence_contact_planning, :template_fan_out_limit)
    Application.put_env(:cadence_contact_planning, :template_fan_out_limit, 10_000)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_contact_planning, :template_fan_out_limit, previous),
        else: Application.delete_env(:cadence_contact_planning, :template_fan_out_limit)
    end)

    assert ContactRequirementTemplates.fan_out_limit() == 10_000

    ids =
      for n <- 1..11 do
        id = "sc-fan-#{n}"
        craft = Spacecraft.new(%{spacecraft_id: id, mission_id: @mission_id, display_name: id})
        {:ok, _} = SpacecraftStore.persist_spacecraft(@organization_id, craft)
        id
      end

    {:ok, template, _} =
      ContactRequirementTemplates.create(
        c.scope,
        @mission_id,
        attrs(%{"kind" => "spacecraft_ids", "spacecraft_ids" => ids}, %{
          schedule_document: %{
            "type" => "fixed_interval",
            "anchor_at" => DateTime.to_iso8601(@now),
            "interval_seconds" => 60,
            "window_offset_seconds" => 0,
            "window_duration_seconds" => 60
          },
          catch_up_policy_document: %{
            "maximum_occurrences_per_run" => 1_000,
            "maximum_lookback_seconds" => 86_400
          }
        }),
        now: @now
      )

    # 1,000 occurrences × 11 spacecraft > 10,000.
    assert {:error, {:template_fan_out_exceeded, 11_000}} =
             ContactRequirementTemplates.materialize(
               c.scope,
               @mission_id,
               template.contact_requirement_template_id,
               @now,
               DateTime.add(@now, 999 * 60, :second),
               now: @now
             )

    assert ContactRequirements.list(@organization_id, @mission_id) == []
  end

  test "a newer version supersedes the older version's future, unplanned requirements", c do
    {:ok, template, _} =
      ContactRequirementTemplates.create(c.scope, @mission_id, plane_one(), now: @now)

    {:ok, first} = materialize(c, template, @now)
    assert length(first) == 4

    {:ok, _, _} =
      ContactRequirementTemplates.version(
        c.scope,
        @mission_id,
        template.contact_requirement_template_id,
        1,
        %{name: "Plane 1 downlinks (5 min)"},
        now: @now
      )

    {:ok, second} = materialize(c, template, @now)
    assert Enum.all?(second, &(&1.status == :created))

    active = ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :active)
    assert length(active) == 4

    assert Enum.all?(active, fn {_, v} ->
             v.metadata["generation"]["contact_requirement_template_version"] == 2
           end)

    canceled = ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :canceled)
    assert length(canceled) == 4
    assert Enum.all?(canceled, fn {r, _} -> r.lifecycle_reason =~ "template_versioned" end)
  end

  test "spacecraft that leave the target lose their future requirements", c do
    {:ok, template, _} =
      ContactRequirementTemplates.create(c.scope, @mission_id, plane_one(), now: @now)

    {:ok, _} = materialize(c, template, @now)

    # sc-b moves to plane 2: the same version re-materializes and sc-b's future requirements go.
    {:ok, craft} = SpacecraftStore.fetch_spacecraft(@organization_id, @mission_id, "sc-b")

    {:ok, _} =
      SpacecraftStore.update_spacecraft(@organization_id, %{
        craft
        | metadata: %{"plane" => 2}
      })

    {:ok, again} = materialize(c, template, @now)
    assert again |> Enum.map(& &1.requirement_version.spacecraft_id) |> Enum.uniq() == ["sc-a"]

    canceled = ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :canceled)
    assert length(canceled) == 2

    assert Enum.all?(canceled, fn {r, v} ->
             v.spacecraft_id == "sc-b" and r.lifecycle_reason =~ "left_template_target"
           end)
  end

  test "requirements whose window has started are left alone", c do
    {:ok, template, v1} =
      ContactRequirementTemplates.create(c.scope, @mission_id, plane_one(), now: @now)

    {:ok, _} = materialize(c, template, @now)

    later = DateTime.add(@now, 3_600, :second)

    assert %{superseded: 0} =
             TemplateSupersession.supersede(c.scope, v1, [], later, {@now, later})

    assert length(
             ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :active)
           ) ==
             4
  end

  test "materializing with supersede: false (a reviewed fleet start) cancels nothing", c do
    {:ok, template, _} =
      ContactRequirementTemplates.create(c.scope, @mission_id, plane_one(), now: @now)

    {:ok, _} = materialize(c, template, @now)

    {:ok, _, _} =
      ContactRequirementTemplates.version(
        c.scope,
        @mission_id,
        template.contact_requirement_template_id,
        1,
        %{name: "Plane 1 v2"},
        now: @now
      )

    {:ok, _} =
      ContactRequirementTemplates.materialize(
        c.scope,
        @mission_id,
        template.contact_requirement_template_id,
        @now,
        DateTime.add(@now, 3_599, :second),
        now: @now,
        supersede: false
      )

    # v1 and v2 requirements are both still active: the reviewed inputs stay valid.
    assert length(
             ContactRequirements.list(@organization_id, @mission_id, lifecycle_state: :active)
           ) ==
             8
  end

  defp plane_one, do: attrs(%{"kind" => "plane", "plane" => 1})

  defp materialize(c, template, now) do
    ContactRequirementTemplates.materialize(
      c.scope,
      @mission_id,
      template.contact_requirement_template_id,
      now,
      DateTime.add(now, 3_599, :second),
      now: now
    )
  end

  defp attrs(target, overrides \\ %{}) do
    Map.merge(
      %{
        name: "Plane 1 downlinks",
        target_document: target,
        schedule_document: %{
          "type" => "fixed_interval",
          "anchor_at" => DateTime.to_iso8601(@now),
          "interval_seconds" => 1_800,
          "window_offset_seconds" => 600,
          "window_duration_seconds" => 1_200
        },
        requirement_document: %{
          "service_direction" => "downlink",
          "contact_intent" => "recurring_payload_downlink",
          "success_measure" => "minimum_duration",
          "minimum_duration_seconds" => 300,
          "preferred_duration_seconds" => 300,
          "minimum_data_volume_bytes" => nil,
          "contact_count" => 1,
          "minimum_separation_seconds" => 0,
          "priority" => "routine",
          "provider_constraints_document" => %{"allowed" => [], "excluded" => []},
          "station_constraints_document" => %{"allowed" => [], "excluded" => []},
          "policy_constraints_document" => %{},
          "approval_policy_document" => %{"mode" => "manual"},
          "rationale" => "Targeted template test",
          "metadata" => %{}
        },
        catch_up_policy_document: %{
          "maximum_occurrences_per_run" => 10,
          "maximum_lookback_seconds" => 86_400
        }
      },
      overrides
    )
  end

  defp scope(organization) do
    user =
      User.new(%{
        user_id: "targeted-template-admin",
        email: "targeted-template-admin@example.test",
        display_name: "Targeted Admin"
      })

    Scope.new(%{
      user: user,
      organization_id: organization.organization_id,
      organization: organization,
      organization_membership:
        OrganizationMembership.new(%{
          user_id: user.user_id,
          organization_id: organization.organization_id,
          role: :organization_admin
        })
    })
  end
end
