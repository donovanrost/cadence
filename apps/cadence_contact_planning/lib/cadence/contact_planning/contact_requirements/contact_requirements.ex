defmodule Cadence.ContactPlanning.ContactRequirements.ContactRequirements do
  @moduledoc "Authorized persistence boundary for versioned mission Contact Requirements."

  import Ecto.Query

  alias Cadence.Boundary.Ids
  alias Ecto.{Changeset, Multi}

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  alias Cadence.ContactPlanning.PlanUpdates

  alias Cadence.ContactPlanning.ContactRequirements.Contracts.{
    ContactRequirement,
    ContactRequirementVersion
  }

  alias Cadence.Platform.Missions

  alias Cadence.ContactPlanning.ContactRequirements.Store.{
    ContactRequirementRow,
    ContactRequirementVersionRow
  }

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Platform.Repo

  @content_fields [
    :spacecraft_id,
    :service_direction,
    :contact_intent,
    :earliest_start,
    :latest_end,
    :success_measure,
    :minimum_duration_seconds,
    :preferred_duration_seconds,
    :minimum_data_volume_bytes,
    :contact_count,
    :minimum_separation_seconds,
    :max_gap_seconds,
    :priority,
    :provider_constraints_document,
    :station_constraints_document,
    :policy_constraints_document,
    :approval_policy_document,
    :rationale,
    :metadata
  ]

  @numeric_fields [
    :minimum_duration_seconds,
    :preferred_duration_seconds,
    :minimum_data_volume_bytes,
    :contact_count,
    :minimum_separation_seconds,
    :max_gap_seconds
  ]

  @doc "Persists requirements built from a validated template inside the caller's transaction."
  def insert_materialized_batch([]), do: :ok

  def insert_materialized_batch(items) when is_list(items) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    requirements =
      Enum.map(items, &ContactRequirementRow.insert_attrs(&1.requirement, &1.version, now))

    versions = Enum.map(items, &ContactRequirementVersionRow.insert_attrs(&1.version))

    with :ok <- insert_materialized_rows(ContactRequirementRow, requirements),
         do: insert_materialized_rows(ContactRequirementVersionRow, versions)
  end

  defp insert_materialized_rows(schema, rows) do
    {count, _} = Repo.insert_all(schema, rows)
    if count == length(rows), do: :ok, else: {:error, :fleet_planning_review_changed}
  end

  @doc "Cancels exact stale versions after the caller has locked their referencing plans."
  def cancel_superseded(_scope, _mission_id, [], _as_of), do: :ok

  def cancel_superseded(%Scope{} = scope, mission_id, cancellations, as_of) do
    with :ok <- authorize_edit(scope, mission_id),
         {:ok, actor} <- actor_id(scope) do
      {:ok, changed_at} = Ecto.Type.cast(:utc_datetime_usec, as_of)
      updated_at = now([])

      cancellations
      |> Enum.sort_by(& &1.id)
      |> Enum.chunk_every(500)
      |> Enum.each(
        &cancel_superseded_batch(
          scope.organization_id,
          mission_id,
          &1,
          actor,
          changed_at,
          updated_at
        )
      )
    end
  end

  defp cancel_superseded_batch(
         organization_id,
         mission_id,
         cancellations,
         actor,
         changed_at,
         updated_at
       ) do
    types = %{id: :string, version: :integer, reason: :string}

    ContactRequirementRow
    |> join(:inner, [r], stale in values(cancellations, types),
      on: r.contact_requirement_id == stale.id and r.current_version == stale.version
    )
    |> where(
      [r],
      r.organization_id == ^organization_id and r.mission_id == ^mission_id and
        r.lifecycle_state == "active"
    )
    |> update([_r, stale],
      set: [
        lifecycle_state: "canceled",
        lifecycle_changed_by: ^actor,
        lifecycle_changed_at: ^changed_at,
        lifecycle_reason: stale.reason,
        updated_at: ^updated_at
      ]
    )
    |> Repo.update_all([])
  end

  @spec create(Scope.t(), binary(), map(), keyword()) ::
          {:ok, ContactRequirement.t(), ContactRequirementVersion.t()} | {:error, term()}
  def create(%Scope{} = current_scope, mission_id, attrs, opts \\ []) do
    create_unpublished(current_scope, mission_id, attrs, opts)
    |> PlanUpdates.published(current_scope.organization_id, mission_id)
    |> PlanUpdates.setup_published(current_scope.organization_id, mission_id)
  end

  defp create_unpublished(%Scope{} = current_scope, mission_id, attrs, opts)
       when is_binary(mission_id) and is_map(attrs) and is_list(opts) do
    with {:ok, requirement, version} <- prepare_create(current_scope, mission_id, attrs, opts) do
      Multi.new()
      |> Multi.insert(:requirement, ContactRequirementRow.changeset(requirement, version))
      |> Multi.insert(:version, ContactRequirementVersionRow.changeset(version))
      |> Repo.transaction()
      |> normalize_create_result()
    end
  end

  @doc "Prepare an authorized declaration using the same normalization and validation as persistence, without writing rows."
  @spec prepare_create(Scope.t(), binary(), map(), keyword()) ::
          {:ok, ContactRequirement.t(), ContactRequirementVersion.t()} | {:error, term()}
  def prepare_create(%Scope{} = current_scope, mission_id, attrs, opts \\ [])
      when is_binary(mission_id) and is_map(attrs) and is_list(opts) do
    now = now(opts)

    with :ok <- authorize_edit(current_scope, mission_id),
         {:ok, _mission} <-
           Missions.fetch_mission(current_scope.organization_id, mission_id),
         {:ok, actor_id} <- actor_id(current_scope),
         requirement_id <-
           value(attrs, :contact_requirement_id, Ids.new("contact_requirement")),
         {:ok, version} <-
           build_version(
             nil,
             attrs,
             current_scope.organization_id,
             mission_id,
             requirement_id,
             1,
             actor_id,
             now
           ),
         :ok <- validate_spacecraft(version),
         :ok <- validate_content(version) do
      requirement =
        ContactRequirement.new(%{
          contact_requirement_id: requirement_id,
          organization_id: current_scope.organization_id,
          mission_id: mission_id,
          current_version: 1,
          lifecycle_state: :active,
          created_by: actor_id,
          lifecycle_changed_by: actor_id,
          lifecycle_changed_at: now,
          lifecycle_reason: "created"
        })

      {:ok, requirement, version}
    end
  end

  @spec version(Scope.t(), binary(), binary(), pos_integer(), map(), keyword()) ::
          {:ok, ContactRequirement.t(), ContactRequirementVersion.t()} | {:error, term()}
  def version(
        %Scope{} = current_scope,
        mission_id,
        requirement_id,
        expected_version,
        attrs,
        opts \\ []
      ) do
    version_unpublished(current_scope, mission_id, requirement_id, expected_version, attrs, opts)
    |> PlanUpdates.published(current_scope.organization_id, mission_id)
    |> PlanUpdates.setup_published(current_scope.organization_id, mission_id)
  end

  defp version_unpublished(
         %Scope{} = current_scope,
         mission_id,
         requirement_id,
         expected_version,
         attrs,
         opts
       )
       when is_binary(mission_id) and is_binary(requirement_id) and
              is_integer(expected_version) and expected_version > 0 and is_map(attrs) and
              is_list(opts) do
    now = now(opts)

    with :ok <- authorize_edit(current_scope, mission_id),
         {:ok, _mission} <-
           Missions.fetch_mission(current_scope.organization_id, mission_id),
         {:ok, actor_id} <- actor_id(current_scope) do
      Repo.transaction(fn ->
        version_transaction(
          current_scope.organization_id,
          mission_id,
          requirement_id,
          expected_version,
          attrs,
          actor_id,
          now
        )
      end)
      |> normalize_version_result()
    end
  end

  @spec close(Scope.t(), binary(), binary(), pos_integer(), binary(), keyword()) ::
          {:ok, ContactRequirement.t()} | {:error, term()}
  def close(current_scope, mission_id, requirement_id, expected_version, reason, opts \\ []) do
    close_unpublished(current_scope, mission_id, requirement_id, expected_version, reason, opts)
    |> PlanUpdates.published(current_scope.organization_id, mission_id)
    |> PlanUpdates.setup_published(current_scope.organization_id, mission_id)
  end

  defp close_unpublished(
         current_scope,
         mission_id,
         requirement_id,
         expected_version,
         reason,
         opts
       ) do
    transition(
      current_scope,
      mission_id,
      requirement_id,
      expected_version,
      :closed,
      reason,
      opts
    )
  end

  @spec cancel(Scope.t(), binary(), binary(), pos_integer(), binary(), keyword()) ::
          {:ok, ContactRequirement.t()} | {:error, term()}
  def cancel(current_scope, mission_id, requirement_id, expected_version, reason, opts \\ []) do
    cancel_unpublished(current_scope, mission_id, requirement_id, expected_version, reason, opts)
    |> PlanUpdates.published(current_scope.organization_id, mission_id)
    |> PlanUpdates.setup_published(current_scope.organization_id, mission_id)
  end

  defp cancel_unpublished(
         current_scope,
         mission_id,
         requirement_id,
         expected_version,
         reason,
         opts
       ) do
    transition(
      current_scope,
      mission_id,
      requirement_id,
      expected_version,
      :canceled,
      reason,
      opts
    )
  end

  @spec fetch(binary(), binary(), binary()) ::
          {:ok, ContactRequirement.t(), ContactRequirementVersion.t()} | {:error, term()}
  def fetch(organization_id, mission_id, requirement_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(requirement_id) do
    case Repo.get_by(ContactRequirementRow,
           organization_id: organization_id,
           mission_id: mission_id,
           contact_requirement_id: requirement_id
         ) do
      nil ->
        {:error, :contact_requirement_not_found}

      row ->
        with {:ok, version} <-
               fetch_version(organization_id, mission_id, requirement_id, row.current_version) do
          {:ok, ContactRequirementRow.to_domain(row), version}
        end
    end
  end

  @spec fetch_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, ContactRequirementVersion.t()} | {:error, term()}
  def fetch_version(organization_id, mission_id, requirement_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(requirement_id) and
             is_integer(version) and version > 0 do
    case Repo.get_by(ContactRequirementVersionRow,
           organization_id: organization_id,
           mission_id: mission_id,
           contact_requirement_id: requirement_id,
           version: version
         ) do
      nil -> {:error, :contact_requirement_version_not_found}
      row -> {:ok, ContactRequirementVersionRow.to_domain(row)}
    end
  end

  @doc "Counts a mission's requirements in SQL (`:lifecycle_state`), loading none."
  @spec count(binary(), binary(), keyword()) :: non_neg_integer()
  def count(organization_id, mission_id, opts \\ []) do
    ContactRequirementRow
    |> where(
      [requirement],
      requirement.organization_id == ^organization_id and requirement.mission_id == ^mission_id
    )
    |> maybe_filter_lifecycle(opts[:lifecycle_state])
    |> Repo.aggregate(:count)
  end

  @doc """
  The current requirements of a mission (`:lifecycle_state`; `:overlapping`, a `{from, until}`
  keeps those whose window overlaps it).
  """
  @spec list(binary(), binary(), keyword()) ::
          [{ContactRequirement.t(), ContactRequirementVersion.t()}]
  def list(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    ContactRequirementRow
    |> join(:inner, [requirement], version in ContactRequirementVersionRow,
      on:
        version.organization_id == requirement.organization_id and
          version.mission_id == requirement.mission_id and
          version.contact_requirement_id == requirement.contact_requirement_id and
          version.version == requirement.current_version
    )
    |> where(
      [requirement],
      requirement.organization_id == ^organization_id and requirement.mission_id == ^mission_id
    )
    |> maybe_filter_lifecycle(opts[:lifecycle_state])
    |> maybe_overlapping(opts[:overlapping])
    |> order_by([requirement, version],
      asc: version.latest_end,
      desc: version.priority,
      asc: requirement.contact_requirement_id
    )
    |> select([requirement, version], {requirement, version})
    |> Repo.all()
    |> Enum.map(fn {requirement, version} ->
      {ContactRequirementRow.to_domain(requirement),
       ContactRequirementVersionRow.to_domain(version)}
    end)
  end

  @doc """
  What decides a template day (`TemplateDays`, DECISIONS #86), per requirement id:
  `%{lifecycle_state, lifecycle_reason, current_version, earliest_start}` (state as stored).
  `lock: true` share-locks the requirements.
  """
  @spec day_facts(binary(), binary(), [binary()], boolean()) :: %{binary() => map()}
  def day_facts(_organization_id, _mission_id, [], _lock?), do: %{}

  def day_facts(organization_id, mission_id, requirement_ids, lock?) do
    query =
      ContactRequirementRow
      |> join(:inner, [r], v in ContactRequirementVersionRow,
        on:
          v.organization_id == r.organization_id and v.mission_id == r.mission_id and
            v.contact_requirement_id == r.contact_requirement_id and
            v.version == r.current_version
      )
      |> where(
        [r],
        r.organization_id == ^organization_id and r.mission_id == ^mission_id and
          r.contact_requirement_id in ^requirement_ids
      )
      |> order_by([r], asc: r.contact_requirement_id)
      |> select([r, v], %{
        id: r.contact_requirement_id,
        lifecycle_state: r.lifecycle_state,
        lifecycle_reason: r.lifecycle_reason,
        current_version: r.current_version,
        earliest_start: v.earliest_start
      })

    query = if lock?, do: Ecto.Query.lock(query, [r], fragment("FOR SHARE OF ?", r)), else: query
    query |> Repo.all() |> Map.new(&{&1.id, &1})
  end

  @doc """
  Active requirements generated by the given templates whose window starts
  after `starts_after`, at their current version.
  """
  @spec list_generated(binary(), binary(), [binary()], DateTime.t()) ::
          [{ContactRequirement.t(), ContactRequirementVersion.t()}]
  def list_generated(_organization_id, _mission_id, [], _starts_after), do: []

  def list_generated(organization_id, mission_id, template_ids, %DateTime{} = starts_after)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(template_ids) do
    ContactRequirementRow
    |> join(:inner, [requirement], version in ContactRequirementVersionRow,
      on:
        version.organization_id == requirement.organization_id and
          version.mission_id == requirement.mission_id and
          version.contact_requirement_id == requirement.contact_requirement_id and
          version.version == requirement.current_version
    )
    |> where(
      [requirement],
      requirement.organization_id == ^organization_id and requirement.mission_id == ^mission_id
    )
    |> where([requirement], requirement.lifecycle_state == "active")
    |> where([_requirement, version], version.earliest_start > ^starts_after)
    |> where(
      [_requirement, version],
      fragment(
        "?->'value'->'generation'->>'contact_requirement_template_id'",
        version.metadata
      ) in ^template_ids
    )
    |> select([requirement, version], {requirement, version})
    |> Repo.all()
    |> Enum.map(fn {requirement, version} ->
      {ContactRequirementRow.to_domain(requirement),
       ContactRequirementVersionRow.to_domain(version)}
    end)
  end

  @doc "Requirements by id at their current version, in one query: `%{id => {requirement, version}}`."
  @spec fetch_many(binary(), binary(), [binary()]) :: %{
          binary() => {ContactRequirement.t(), ContactRequirementVersion.t()}
        }
  def fetch_many(_organization_id, _mission_id, []), do: %{}

  def fetch_many(organization_id, mission_id, ids) do
    requirements =
      ContactRequirementRow
      |> where(
        [r],
        r.organization_id == ^organization_id and r.mission_id == ^mission_id and
          r.contact_requirement_id in ^ids
      )
      |> Repo.all()

    current_versions = Map.new(requirements, &{&1.contact_requirement_id, &1.current_version})

    versions =
      ContactRequirementVersionRow
      |> where(
        [v],
        v.organization_id == ^organization_id and v.mission_id == ^mission_id and
          v.contact_requirement_id in ^Map.keys(current_versions) and
          v.version in ^Enum.uniq(Map.values(current_versions))
      )
      |> Repo.all()
      |> Map.new(&{{&1.contact_requirement_id, &1.version}, &1})

    Enum.reduce(requirements, %{}, fn requirement, found ->
      case Map.get(versions, {requirement.contact_requirement_id, requirement.current_version}) do
        nil ->
          found

        version ->
          Map.put(found, requirement.contact_requirement_id, {
            ContactRequirementRow.to_domain(requirement),
            ContactRequirementVersionRow.to_domain(version)
          })
      end
    end)
  end

  @doc "Locks a requirement row `FOR UPDATE` (inside a transaction) and returns it."
  @spec lock(binary(), binary(), binary()) :: {:ok, ContactRequirement.t()} | {:error, term()}
  def lock(organization_id, mission_id, requirement_id) do
    with {:ok, row} <- lock_requirement(organization_id, mission_id, requirement_id),
         do: {:ok, ContactRequirementRow.to_domain(row)}
  end

  @spec list_versions(binary(), binary(), binary()) :: [ContactRequirementVersion.t()]
  def list_versions(organization_id, mission_id, requirement_id) do
    ContactRequirementVersionRow
    |> where(
      [version],
      version.organization_id == ^organization_id and version.mission_id == ^mission_id and
        version.contact_requirement_id == ^requirement_id
    )
    |> order_by([version], desc: version.version)
    |> Repo.all()
    |> Enum.map(&ContactRequirementVersionRow.to_domain/1)
  end

  @doc "Bounded immutable history, anchored at the version reviewed by the caller."
  def list_versions_page(organization_id, mission_id, requirement_id, through_version, page)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(requirement_id) and
             is_integer(through_version) and through_version in 1..9_007_199_254_740_991 and
             is_integer(page) and page in 1..1_000_000 do
    rows =
      version_history_query(organization_id, mission_id, requirement_id, through_version)
      |> order_by([version], desc: version.version)
      |> offset(^((page - 1) * 25))
      |> limit(26)
      |> Repo.all()

    {:ok,
     %{
       entries: rows |> Enum.take(25) |> Enum.map(&ContactRequirementVersionRow.to_domain/1),
       more?: length(rows) > 25
     }}
  end

  def list_versions_page(_, _, _, _, _), do: {:error, :invalid_requirement_history_page}

  defp version_history_query(organization_id, mission_id, requirement_id, through_version) do
    from(version in ContactRequirementVersionRow,
      where:
        version.organization_id == ^organization_id and version.mission_id == ^mission_id and
          version.contact_requirement_id == ^requirement_id and
          version.version <= ^through_version
    )
  end

  @doc "A bounded live ledger page. Missing current versions are errors, not absent requirements."
  def list_page(organization_id, mission_id, page, state)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_integer(page) and page in 1..1_000_000 and
             state in [nil, :active, :closed, :canceled] do
    rows =
      ContactRequirementRow
      |> where(
        [requirement],
        requirement.organization_id == ^organization_id and requirement.mission_id == ^mission_id
      )
      |> maybe_filter_lifecycle(state)
      |> join(:left, [requirement], version in ContactRequirementVersionRow,
        on:
          version.organization_id == requirement.organization_id and
            version.mission_id == requirement.mission_id and
            version.contact_requirement_id == requirement.contact_requirement_id and
            version.version == requirement.current_version
      )
      |> order_by([requirement], asc: requirement.contact_requirement_id)
      |> offset(^((page - 1) * 25))
      |> limit(26)
      |> select([requirement, version], {requirement, version})
      |> Repo.all()

    project_page(rows)
  end

  defp project_page(rows) do
    if Enum.any?(rows, fn {_requirement, version} -> is_nil(version) end) do
      {:error, :contact_requirement_version_not_found}
    else
      entries =
        rows
        |> Enum.take(25)
        |> Enum.map(fn {requirement, version} ->
          {ContactRequirementRow.to_domain(requirement),
           ContactRequirementVersionRow.to_domain(version)}
        end)

      {:ok, %{entries: entries, more?: length(rows) > 25}}
    end
  end

  defp transition(
         %Scope{} = current_scope,
         mission_id,
         requirement_id,
         expected_version,
         lifecycle_state,
         reason,
         opts
       )
       when lifecycle_state in [:closed, :canceled] and is_binary(mission_id) and
              is_binary(requirement_id) and is_integer(expected_version) and
              expected_version > 0 and is_list(opts) do
    normalized_reason = reason |> to_string() |> String.trim()
    now = now(opts)

    with :ok <- authorize_edit(current_scope, mission_id),
         {:ok, _mission} <-
           Missions.fetch_mission(current_scope.organization_id, mission_id),
         {:ok, actor_id} <- actor_id(current_scope),
         :ok <- required_reason(normalized_reason) do
      Repo.transaction(fn ->
        transition_transaction(
          current_scope.organization_id,
          mission_id,
          requirement_id,
          expected_version,
          lifecycle_state,
          normalized_reason,
          actor_id,
          now
        )
      end)
      |> normalize_transition_result()
    end
  end

  defp version_transaction(
         organization_id,
         mission_id,
         requirement_id,
         expected_version,
         attrs,
         actor_id,
         now
       ) do
    with {:ok, row} <- lock_requirement(organization_id, mission_id, requirement_id),
         :ok <- active_requirement(row),
         :ok <- expected_version(row, expected_version),
         {:ok, current} <- fetch_version_row(row, row.current_version),
         {:ok, next_version} <- build_next_version(row, current, attrs, actor_id, now),
         :ok <- validate_spacecraft(next_version),
         :ok <- validate_content(next_version),
         {:ok, _version_row} <- Repo.insert(ContactRequirementVersionRow.changeset(next_version)),
         {:ok, updated_row} <- update_current_version(row, next_version) do
      {ContactRequirementRow.to_domain(updated_row), next_version}
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp build_next_version(row, current, attrs, actor_id, now) do
    build_version(
      ContactRequirementVersionRow.to_domain(current),
      attrs,
      row.organization_id,
      row.mission_id,
      row.contact_requirement_id,
      row.current_version + 1,
      actor_id,
      now
    )
  end

  defp update_current_version(row, next_version) do
    row
    |> ContactRequirementRow.projection_changeset(%{
      current_version: next_version.version,
      current_version_at: next_version.created_at,
      lifecycle_state: "active",
      lifecycle_changed_by: row.lifecycle_changed_by,
      lifecycle_changed_at: row.lifecycle_changed_at,
      lifecycle_reason: row.lifecycle_reason
    })
    |> Repo.update()
  end

  defp transition_transaction(
         organization_id,
         mission_id,
         requirement_id,
         expected_version,
         lifecycle_state,
         reason,
         actor_id,
         now
       ) do
    with {:ok, row} <- lock_requirement(organization_id, mission_id, requirement_id),
         :ok <- active_requirement(row),
         :ok <- expected_version(row, expected_version),
         {:ok, updated} <- update_lifecycle(row, lifecycle_state, reason, actor_id, now) do
      ContactRequirementRow.to_domain(updated)
    else
      {:error, error} -> Repo.rollback(error)
    end
  end

  defp update_lifecycle(row, lifecycle_state, reason, actor_id, now) do
    row
    |> ContactRequirementRow.projection_changeset(%{
      current_version: row.current_version,
      lifecycle_state: Atom.to_string(lifecycle_state),
      lifecycle_changed_by: actor_id,
      lifecycle_changed_at: now,
      lifecycle_reason: reason
    })
    |> Repo.update()
  end

  defp build_version(
         previous,
         attrs,
         organization_id,
         mission_id,
         requirement_id,
         version,
         actor_id,
         created_at
       ) do
    defaults = if previous, do: Map.from_struct(previous), else: %{}

    content =
      Enum.reduce(@content_fields, defaults, fn field, acc ->
        case fetch_value(attrs, field) do
          {:ok, item} -> Map.put(acc, field, normalize_input(field, item))
          :error -> acc
        end
      end)

    {:ok,
     ContactRequirementVersion.new(
       Map.merge(content, %{
         contact_requirement_version_id: Ids.new("contact_requirement_version"),
         contact_requirement_id: requirement_id,
         organization_id: organization_id,
         mission_id: mission_id,
         version: version,
         created_by: actor_id,
         created_at: created_at,
         content_sha256: nil
       })
     )}
  rescue
    error in ArgumentError -> {:error, {:invalid_contact_requirement, error.message}}
  end

  defp validate_spacecraft(version) do
    case Spacecraft.fetch_spacecraft(
           version.organization_id,
           version.mission_id,
           version.spacecraft_id
         ) do
      {:ok, _spacecraft} -> :ok
      {:error, _reason} -> {:error, :contact_requirement_spacecraft_not_found}
    end
  end

  @doc false
  @spec validate_content(ContactRequirementVersion.t()) :: :ok | {:error, term()}
  def validate_content(%ContactRequirementVersion{} = version) do
    with :ok <- validate_text(version.contact_intent, 120, :contact_intent),
         :ok <- validate_text(version.rationale, 2_000, :rationale),
         :ok <- validate_document(version.provider_constraints_document, 16_384),
         :ok <- validate_document(version.station_constraints_document, 16_384),
         :ok <- validate_document(version.policy_constraints_document, 16_384),
         :ok <- validate_document(version.approval_policy_document, 8_192),
         :ok <- validate_document(version.metadata, 32_768),
         :ok <- validate_reference_constraints(version.provider_constraints_document),
         :ok <- validate_reference_constraints(version.station_constraints_document),
         :ok <- validate_max_gap(version) do
      validate_approval_policy(version.approval_policy_document)
    end
  end

  defp validate_max_gap(version) do
    case ContactRequirementVersion.max_gap_error(version) do
      :ok ->
        :ok

      {:error, message} ->
        {:error, {:contact_requirement_field_invalid, :max_gap_seconds, message}}
    end
  end

  defp validate_text(item, maximum, field) when is_binary(item) do
    if String.length(item) <= maximum,
      do: :ok,
      else: {:error, {:contact_requirement_field_too_large, field, maximum}}
  end

  defp validate_document(document, maximum) do
    if byte_size(:erlang.term_to_binary(document, [:deterministic])) <= maximum,
      do: :ok,
      else: {:error, :contact_requirement_document_too_large}
  end

  defp validate_reference_constraints(document) do
    allowed = Map.get(document, "allowed", [])
    excluded = Map.get(document, "excluded", [])

    cond do
      not string_list?(allowed) or not string_list?(excluded) ->
        {:error, :invalid_contact_requirement_constraints}

      not MapSet.disjoint?(MapSet.new(allowed), MapSet.new(excluded)) ->
        {:error, :conflicting_contact_requirement_constraints}

      true ->
        :ok
    end
  end

  defp validate_approval_policy(%{"mode" => "manual"}), do: :ok
  defp validate_approval_policy(%{"mode" => "bounded_automatic"}), do: :ok
  defp validate_approval_policy(_document), do: {:error, :unsupported_contact_plan_approval_mode}

  defp string_list?(items),
    do: is_list(items) and Enum.all?(items, &(is_binary(&1) and &1 != ""))

  defp lock_requirement(organization_id, mission_id, requirement_id) do
    case ContactRequirementRow
         |> where(
           [requirement],
           requirement.organization_id == ^organization_id and
             requirement.mission_id == ^mission_id and
             requirement.contact_requirement_id == ^requirement_id
         )
         |> lock("FOR UPDATE")
         |> Repo.one() do
      nil -> {:error, :contact_requirement_not_found}
      row -> {:ok, row}
    end
  end

  defp fetch_version_row(row, version) do
    case Repo.get_by(ContactRequirementVersionRow,
           organization_id: row.organization_id,
           mission_id: row.mission_id,
           contact_requirement_id: row.contact_requirement_id,
           version: version
         ) do
      nil -> {:error, :contact_requirement_version_not_found}
      version_row -> {:ok, version_row}
    end
  end

  defp active_requirement(%ContactRequirementRow{lifecycle_state: "active"}), do: :ok
  defp active_requirement(_row), do: {:error, :contact_requirement_not_active}

  defp expected_version(%ContactRequirementRow{current_version: version}, version), do: :ok
  defp expected_version(_row, _version), do: {:error, :stale_contact_requirement_version}

  defp required_reason(""), do: {:error, :contact_requirement_transition_reason_required}
  defp required_reason(_reason), do: :ok

  @doc """
  Who may create, version, close or cancel a requirement: any mission operator
  (`:operate_mission`). A requirement says what to plan for; nothing books until a contact plan
  is approved or an automation grant books on its terms, so the human decision sits there
  (#1160 row 4). The check every write here makes, and `planning.requirement.edit`
  (`Cadence.ContactPlanning.PlanningPolicies.PlanningPolicy.permissions/2`) reports.
  """
  @spec authorize_edit(Scope.t(), binary()) :: :ok | {:error, term()}
  def authorize_edit(current_scope, mission_id) do
    Policy.authorize(current_scope, :operate_mission, %{
      organization_id: current_scope.organization_id,
      mission_id: mission_id
    })
  end

  defp actor_id(%Scope{actor_kind: :user, user: %{user_id: user_id}})
       when is_binary(user_id) and user_id != "",
       do: {:ok, user_id}

  defp actor_id(%Scope{
         actor_kind: :service,
         service_identity: %{service_identity_id: service_identity_id}
       })
       when is_binary(service_identity_id) and service_identity_id != "",
       do: {:ok, service_identity_id}

  defp actor_id(%Scope{}), do: {:error, :authenticated_actor_required}

  defp maybe_overlapping(query, nil), do: query

  defp maybe_overlapping(query, {from, until}),
    do:
      where(
        query,
        [_requirement, version],
        version.earliest_start < ^until and version.latest_end > ^from
      )

  defp maybe_filter_lifecycle(query, nil), do: query

  defp maybe_filter_lifecycle(query, lifecycle_state)
       when lifecycle_state in [:active, :closed, :canceled] do
    where(query, [requirement], requirement.lifecycle_state == ^Atom.to_string(lifecycle_state))
  end

  defp normalize_create_result({:ok, %{requirement: requirement, version: version}}) do
    {:ok, ContactRequirementRow.to_domain(requirement),
     ContactRequirementVersionRow.to_domain(version)}
  end

  defp normalize_create_result({:error, _operation, %Changeset{} = changeset, _changes}),
    do: {:error, changeset}

  defp normalize_create_result({:error, _operation, reason, _changes}), do: {:error, reason}

  defp normalize_version_result({:ok, {requirement, version}}),
    do: {:ok, requirement, version}

  defp normalize_version_result({:error, reason}), do: {:error, reason}

  defp normalize_transition_result({:ok, requirement}), do: {:ok, requirement}
  defp normalize_transition_result({:error, reason}), do: {:error, reason}

  defp normalize_input(field, "") when field in @numeric_fields, do: nil

  defp normalize_input(field, item) when field in @numeric_fields and is_binary(item) do
    case Integer.parse(item) do
      {integer, ""} -> integer
      _other -> item
    end
  end

  defp normalize_input(_field, item), do: item

  defp fetch_value(attrs, key) do
    cond do
      Map.has_key?(attrs, key) -> {:ok, Map.fetch!(attrs, key)}
      Map.has_key?(attrs, Atom.to_string(key)) -> {:ok, Map.fetch!(attrs, Atom.to_string(key))}
      true -> :error
    end
  end

  defp value(attrs, key, default),
    do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))

  defp now(opts),
    do: opts |> Keyword.get(:now, DateTime.utc_now()) |> DateTime.truncate(:microsecond)
end
