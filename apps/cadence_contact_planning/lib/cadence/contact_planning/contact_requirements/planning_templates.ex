defmodule Cadence.ContactPlanning.ContactRequirements.PlanningTemplates do
  @moduledoc """
  Console CP1/CP3: targeted contact requirement templates (DECISIONS #37,
  docs/apogee/domain/contact-templates.md) as the Setup screen reads and edits
  them, plus the planning summary.

  The wire `target` is the version's `target_document` (`TemplateTargets`);
  the wire `document` is `%{schedule, requirement, catch_up_policy}`. Writes
  go through `ContactRequirementTemplates` (organization admins), which
  validates and versions them; templates aren't change sets (planning policy,
  not mission configuration).
  """

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Auth.Contracts.Scope

  alias Cadence.ContactPlanning.ContactRequirements.{
    ContactRequirementTemplates,
    ContactRequirementTemplateVersion,
    RequirementSchedule,
    TemplateDescriptions,
    TemplateTargets
  }

  alias Cadence.ContactPlanning.ContactRequirements.TemplateTargets.Reads

  alias Cadence.ContactPlanning.ContactRequirements.PlanningOperations
  alias Cadence.ContactPlanning.PlanningPolicies.PlanningPolicy
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes

  @day 86_400
  # 31 days at the 60 s minimum interval.
  @max_preview_occurrences 44_640

  @doc "Templates that aren't closed, each with its target and rule in words."
  @spec list(binary(), binary()) :: [map()]
  def list(organization_id, mission_id) do
    organization_id
    |> ContactRequirementTemplates.list(mission_id)
    |> Enum.reject(fn {template, _version} -> template.lifecycle_state == :closed end)
    |> rows(organization_id, mission_id)
  end

  # Each template with its target in words and how many craft it applies to: one count statement
  # and the names of the craft the targets name, whatever the fleet.
  defp rows(templates, organization_id, mission_id) do
    counts = counts(organization_id, mission_id, templates)
    names = names(organization_id, mission_id, Enum.map(templates, &elem(&1, 1)))

    Enum.map(templates, fn {template, version} ->
      row(template, version, names, counts[template.contact_requirement_template_id].count)
    end)
  end

  defp counts(organization_id, mission_id, templates) do
    targets =
      Enum.map(templates, fn {template, version} ->
        {template.contact_requirement_template_id, version.target_document}
      end)

    Reads.counts(organization_id, mission_id, targets)
  end

  @spec get(binary(), binary(), binary()) :: {:ok, map()} | {:error, :template_not_found}
  def get(organization_id, mission_id, template_id) do
    case ContactRequirementTemplates.fetch(organization_id, mission_id, template_id) do
      {:ok, template, version} ->
        [listed_row] = rows([{template, version}], organization_id, mission_id)

        listed =
          ContactRequirementTemplates.list_versions(organization_id, mission_id, template_id)

        people = Accounts.member_names(organization_id, actor_ids(template, listed))

        {:ok,
         listed_row
         |> Map.merge(%{
           document: document(version),
           versions: Enum.map(listed, &version_row(&1, people)),
           state_changed: state_changed(template, people)
         })}

      {:error, _missing} ->
        {:error, :template_not_found}
    end
  end

  @doc """
  Pauses, resumes (`:activate`) or closes a template (§11 L2) at `params["expected_version"]`,
  with a required `params["reason"]`. A lifecycle move doesn't bump the version; requirements the
  template already made stay. `{:ok, %{id, state, version}}`.
  """
  @spec transition(Scope.t(), binary(), binary(), :pause | :activate | :close, map()) ::
          {:ok, map()} | {:error, term()}
  def transition(%Scope{} = scope, mission_id, template_id, action, params)
      when action in [:pause, :activate, :close] do
    with {:ok, expected} <- expected_version(params["expected_version"]),
         {:ok, reason} <- reason(params["reason"]),
         {:ok, template} <-
           apply(ContactRequirementTemplates, action, [
             scope,
             mission_id,
             template_id,
             expected,
             reason
           ]) do
      {:ok,
       %{
         id: template.contact_requirement_template_id,
         state: template.lifecycle_state,
         version: template.current_version
       }}
    else
      {:error, :stale_contact_requirement_template_version} ->
        {:error, {:version_conflict, current(scope, mission_id, template_id, :current_version)}}

      {:error, :invalid_template_lifecycle_transition} ->
        {:error,
         {:template_transition_not_allowed,
          current(scope, mission_id, template_id, :lifecycle_state)}}

      {:error, :contact_requirement_template_transition_reason_required} ->
        {:error, {:invalid_params, %{reason: "Say why."}}}

      other ->
        other
    end
  end

  defp current(scope, mission_id, template_id, field) do
    case ContactRequirementTemplates.fetch(scope.organization_id, mission_id, template_id) do
      {:ok, template, _version} -> Map.get(template, field)
      _missing -> nil
    end
  end

  defp reason(reason) when is_binary(reason) do
    case String.trim(reason) do
      "" ->
        reason(nil)

      trimmed ->
        if String.length(trimmed) <= 2_000,
          do: {:ok, trimmed},
          else: {:error, {:invalid_params, %{reason: "must be at most 2000 characters"}}}
    end
  end

  defp reason(_reason), do: {:error, {:invalid_params, %{reason: "Say why."}}}

  # The last lifecycle move a person made; creating and versioning record system reasons.
  defp state_changed(%{lifecycle_reason: r}, _) when r in [nil, "created", "versioned"], do: nil

  defp state_changed(template, people) do
    %{
      state: template.lifecycle_state,
      at: template.lifecycle_changed_at,
      actor: template.lifecycle_changed_by && actor(template.lifecycle_changed_by, people),
      reason: template.lifecycle_reason
    }
  end

  @doc """
  Creates (`template_id` nil) or versions a template from wire params
  `%{"name", "document", "target", "expected_version"}`.
  """
  @spec save(Scope.t(), binary(), binary() | nil | {:new, binary()}, map()) ::
          {:ok, %{id: binary(), version: pos_integer()}} | {:error, term()}
  def save(scope, mission_id, nil, %{"operation_id" => op} = params) when op != nil do
    PlanningOperations.create_once(scope, mission_id, :template, op, fn id ->
      save(scope, mission_id, {:new, id}, Map.delete(params, "operation_id"))
    end)
  end

  def save(scope, mission_id, template_id, params) do
    scope
    |> write(mission_id, template_id, params)
    |> target_error(params)
  end

  defp write(%Scope{} = scope, mission_id, nil, params),
    do: write(scope, mission_id, {:new, nil}, params)

  # `id` is the operation's derived id (PlanningOperations), else the store mints one.
  defp write(%Scope{} = scope, mission_id, {:new, id}, params) do
    attrs =
      if id, do: Map.put(attrs(params), :contact_requirement_template_id, id), else: attrs(params)

    with {:ok, _template, version} <- ContactRequirementTemplates.create(scope, mission_id, attrs) do
      {:ok, %{id: version.contact_requirement_template_id, version: version.version}}
    end
  end

  defp write(%Scope{} = scope, mission_id, template_id, params) do
    with {:ok, expected} <- expected_version(params["expected_version"]),
         {:ok, _template, version} <-
           ContactRequirementTemplates.version(
             scope,
             mission_id,
             template_id,
             expected,
             attrs(params)
           ) do
      {:ok, %{id: template_id, version: version.version}}
    end
  end

  # A one-spacecraft list reports the legacy error; name the ids like any other target.
  defp target_error({:error, :contact_requirement_template_spacecraft_not_found}, params),
    do:
      {:error,
       {:template_target_unknown_spacecraft, get_in(params, ["target", "spacecraft_ids"]) || []}}

  # A requirement field the template carries (#74's max_gap_seconds, say) names its form path.
  defp target_error({:error, {:contact_requirement_field_invalid, field, message}}, _params),
    do: {:error, {:invalid_params, %{"requirement.#{field}" => message}}}

  defp target_error(result, _params), do: result

  @doc """
  What a template would do over `[from, until)`, writing nothing:
  `{spacecraft_count, occurrences, contacts, contacts_per_day, warnings}`.
  Warnings: `applies_to_nobody`, `excluded_outside_target` (with ids).
  """
  @spec preview(Scope.t(), binary(), map(), DateTime.t(), DateTime.t()) ::
          {:ok, map()} | {:error, term()}
  def preview(%Scope{organization_id: organization_id}, mission_id, params, from, until) do
    with {:ok, version} <- draft_version(organization_id, mission_id, params),
         :ok <- TemplateTargets.validate(organization_id, mission_id, version.target_document) do
      %{count: count, outside: outside} =
        organization_id
        |> Reads.counts(mission_id, [{"preview", version.target_document}])
        |> Map.fetch!("preview")

      {:ok, effect(count, outside, version, from, until)}
    end
  end

  @doc "CP1: policy, coverage, templates, what isn't covered, and permissions."
  @spec summary(Scope.t(), binary()) :: map()
  def summary(%Scope{organization_id: organization_id} = scope, mission_id) do
    from = DateTime.utc_now() |> DateTime.truncate(:second)
    until = DateTime.add(from, @day, :second)

    templates =
      ContactRequirementTemplates.list(organization_id, mission_id, lifecycle_state: :active)

    counts = counts(organization_id, mission_id, templates)

    effects =
      Enum.map(templates, fn {template, version} ->
        %{count: count, outside: outside} = counts[template.contact_requirement_template_id]
        effect(count, outside, version, from, until)
      end)

    targets =
      Enum.map(templates, fn {template, version} ->
        {template.contact_requirement_template_id, version.target_document}
      end)

    coverage = Reads.coverage(organization_id, mission_id, targets)

    %{
      policy: policy(organization_id, mission_id),
      coverage: %{
        spacecraft_total: coverage.total,
        covered: coverage.covered,
        contacts_per_day: effects |> Enum.map(& &1.contacts) |> Enum.sum(),
        uplink_passes_per_day:
          templates
          |> Enum.zip(effects)
          |> Enum.filter(fn {{_, v}, _} ->
            v.requirement_document["service_direction"] in ["uplink", "bidirectional"]
          end)
          |> Enum.map(fn {_, effect} -> effect.contacts end)
          |> Enum.sum()
      },
      templates: rows(templates, organization_id, mission_id),
      not_covered: not_covered(organization_id, mission_id, coverage.uncovered),
      permissions: PlanningPolicy.permissions(scope, mission_id)
    }
  end

  # `count` craft the target applies to; `outside` the excluded ids it wouldn't include anyway.
  defp effect(count, outside, version, from, until) do
    # The whole window, not the catch-up bounds (lookback, occurrences per run) that limit
    # one materialization.
    occurrences =
      version.schedule_document
      |> RequirementSchedule.occurrences_between(from, until, @max_preview_occurrences)
      |> Enum.count(&DateTime.before?(&1, until))

    contacts = occurrences * count * (version.requirement_document["contact_count"] || 1)
    days = max(DateTime.diff(until, from), 1) / @day

    %{
      spacecraft_count: count,
      occurrences: occurrences,
      contacts: contacts,
      contacts_per_day: Float.round(contacts / days, 1),
      warnings:
        Enum.reject(
          [
            if(count == 0, do: %{code: "applies_to_nobody"}),
            if(outside != [], do: %{code: "excluded_outside_target", spacecraft_ids: outside})
          ],
          &is_nil/1
        )
    }
  end

  defp row(template, %ContactRequirementTemplateVersion{} = version, names, applies_to_count) do
    %{
      id: template.contact_requirement_template_id,
      name: version.name,
      state: template.lifecycle_state,
      version: version.version,
      target: version.target_document,
      applies_to: TemplateDescriptions.applies_to(version.target_document, names),
      applies_to_count: applies_to_count,
      rule_summary: TemplateDescriptions.rule_summary(version),
      priority: version.requirement_document["priority"]
    }
  end

  defp document(version) do
    %{
      schedule: version.schedule_document,
      requirement: version.requirement_document,
      catch_up_policy: version.catch_up_policy_document
    }
  end

  defp attrs(params) do
    document = params["document"] || %{}

    [
      {:name, params["name"]},
      {:target_document, params["target"]},
      {:schedule_document, document["schedule"]},
      {:requirement_document, document["requirement"]},
      {:catch_up_policy_document, document["catch_up_policy"]}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp draft_version(organization_id, mission_id, params) do
    {:ok,
     params
     |> attrs()
     |> Map.merge(%{
       contact_requirement_template_id: "template_preview",
       organization_id: organization_id,
       mission_id: mission_id,
       created_by: "preview"
     })
     |> ContactRequirementTemplateVersion.new()}
  rescue
    error in ArgumentError -> {:error, {:invalid_contact_requirement_template, error.message}}
  end

  # The craft no active template covers, by profile pin: `uncovered` is `{type_id | nil, count}`.
  defp not_covered(organization_id, mission_id, uncovered) do
    profiles =
      organization_id
      |> SpacecraftTypes.list_spacecraft_types(mission_id)
      |> Map.new(&{&1.spacecraft_type_id, &1.display_name})

    uncovered
    |> Enum.map(fn
      {nil, count} ->
        %{group: "none", label: "No profile", count: count, suggested_target: nil}

      {profile_id, count} ->
        %{
          group: "profile",
          label: Map.get(profiles, profile_id, profile_id),
          count: count,
          suggested_target: %{"kind" => "profile", "spacecraft_type_id" => profile_id}
        }
    end)
    |> Enum.sort_by(&{-&1.count, &1.label})
  end

  defp policy(organization_id, mission_id) do
    case PlanningPolicy.get(organization_id, mission_id) do
      %{active_version: nil} ->
        nil

      %{active_version: active, document: document} ->
        %{version: active, mode: get_in(document || %{}, ["automation", "mode"])}
    end
  end

  # Profile names (a row per profile) and the names of the craft the targets name: only a
  # one-craft target says a craft's name (`TemplateDescriptions.applies_to/2`).
  defp names(organization_id, mission_id, versions) do
    ids =
      for %{target_document: %{"kind" => "spacecraft_ids", "spacecraft_ids" => [id]}} <- versions,
          do: id

    crafts =
      case Spacecraft.display_names(organization_id, mission_id, Enum.uniq(ids)) do
        {:ok, rows} -> Map.new(rows, &{&1["id"], &1["name"]})
        {:error, _too_many} -> %{}
      end

    organization_id
    |> SpacecraftTypes.list_spacecraft_types(mission_id)
    |> Map.new(&{&1.spacecraft_type_id, &1.display_name})
    |> Map.merge(crafts)
  end

  defp version_row(v, people),
    do: %{version: v.version, created_at: v.created_at, actor: actor(v.created_by, people)}

  defp actor_ids(template, versions),
    do: Enum.filter([template.lifecycle_changed_by | Enum.map(versions, & &1.created_by)], & &1)

  # #146 (#468): only an active member is named and keeps their id; never an email.
  defp actor(id, p) when is_map_key(p, id), do: %{kind: "user", id: id, name: p[id]}
  defp actor(_id, _people), do: %{kind: "user", id: nil, name: nil}

  defp expected_version(n) when is_integer(n) and n > 0, do: {:ok, n}
  defp expected_version(_n), do: {:error, {:invalid_params, %{expected_version: "is required"}}}
end
