defmodule Cadence.Fleet.Governance do
  @moduledoc """
  Persistence boundary for mission-scoped governed configuration artifacts.
  """

  import Ecto.Query

  require Logger

  alias Ecto.Changeset
  alias Ecto.Multi

  alias Cadence.Capability.Dispatch.BindingSetMembership, as: Membership

  alias Cadence.Capability.Dispatch.{
    BindingRule,
    BindingSet,
    CapabilityConfig,
    CapabilityInstance,
    Selector
  }

  alias Cadence.Capability.{DefinitionRegistry, ValidationContext}
  alias Cadence.Semantics.Derived.Definition, as: DerivedTelemetryDefinition

  alias Cadence.Fleet.BindingSetHash

  alias Cadence.Fleet.Governance.{
    BindingRuleRow,
    BindingSetRow,
    BindingSetStorage,
    CapabilityInstanceRow,
    DerivedDefinitions
  }

  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Models.PacketDefinitions

  alias Cadence.Fleet.Governance.Persistence, as: GovernancePersistence
  alias Cadence.Platform.Missions
  alias Cadence.Platform.OrganizationScope
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.PacketDefinition

  @spec persist_binding_set(binary(), BindingSet.t()) :: {:ok, BindingSet.t()} | {:error, term()}
  def persist_binding_set(organization_id, %BindingSet{} = binding_set)
      when is_binary(organization_id) do
    with {:ok, scoped_binding_set} <- put_binding_set_scope(binding_set, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_binding_set.organization_id,
             scoped_binding_set.mission_id
           ),
         {:ok, _persisted_binding_set} <- persist_binding_set(scoped_binding_set) do
      {:ok, scoped_binding_set}
    end
  end

  @doc """
  The storage plan of `binding_set` (R147), made without the mission's configuration lock: the
  packet definitions it references are written in their own short transaction (immutable per
  mission, id and version; written again with the same content is a no-op), then the membership
  form is planned and checked exactly as `persist_binding_set/2` does. The plan is only a value:
  `persist_binding_set/3` uses it when the set it is given is exactly (`===`) the planned one, and
  plans again otherwise.
  """
  @spec plan_binding_set(binary(), BindingSet.t()) :: {:ok, map()} | {:error, term()}
  def plan_binding_set(organization_id, %BindingSet{} = binding_set)
      when is_binary(organization_id) do
    with {:ok, scoped} <- put_binding_set_scope(binding_set, organization_id),
         {:ok, _mission} <- Missions.fetch_mission(scoped.organization_id, scoped.mission_id),
         :ok <- validate_binding_set(scoped),
         {:ok, packet_definitions} <- referenced_packet_definitions(scoped.capability_instances),
         {:ok, _rows} <- persist_packet_definitions(packet_definitions) do
      {:ok, %{binding_set: scoped, storage: plan_storage(scoped)}}
    end
  end

  defp persist_packet_definitions(packet_definitions) do
    Repo.transaction(fn -> persist_or_rollback(packet_definitions) end)
  end

  defp persist_or_rollback(packet_definitions) do
    case PacketDefinitions.persist_all(Repo, packet_definitions) do
      {:ok, rows} -> rows
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @spec persist_binding_set(binary(), BindingSet.t(), map() | nil) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def persist_binding_set(organization_id, %BindingSet{} = binding_set, plan)
      when is_binary(organization_id) do
    with {:ok, scoped_binding_set} <- put_binding_set_scope(binding_set, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_binding_set.organization_id,
             scoped_binding_set.mission_id
           ),
         {:ok, _persisted_binding_set} <- persist_scoped(scoped_binding_set, plan) do
      {:ok, scoped_binding_set}
    end
  end

  @spec persist_binding_set(BindingSet.t()) :: {:ok, BindingSet.t()} | {:error, term()}
  def persist_binding_set(%BindingSet{} = binding_set), do: persist_scoped(binding_set, nil)

  defp persist_scoped(%BindingSet{} = binding_set, plan) do
    with :ok <- validate_binding_set(binding_set),
         {:ok, packet_definitions} <-
           referenced_packet_definitions(binding_set.capability_instances) do
      Multi.new()
      |> Multi.run(:packet_definitions, fn repo, _changes ->
        PacketDefinitions.persist_all(repo, packet_definitions)
      end)
      # #447: membership form when it expands back exactly, today's rows otherwise (and said so).
      # A plan made earlier is used only for exactly the set it was made for (R147).
      |> Multi.run(:storage, fn _repo, _changes -> {:ok, storage_for(binding_set, plan)} end)
      # api-ops (#475): a version that already exists is never added to. A membership version
      # re-persisted with the same content writes nothing; with other content it's refused.
      |> Multi.run(:existing, fn repo, _changes -> {:ok, existing_version(repo, binding_set)} end)
      |> Multi.run(:binding_set_row, fn repo, %{storage: storage} ->
        GovernancePersistence.persist_binding_set(repo, binding_set, storage_attrs(storage))
      end)
      |> Multi.run(:binding_rows, fn repo, changes ->
        persist_binding_rows(repo, changes, binding_set)
      end)
      |> Repo.transaction()
      |> case do
        {:ok, _changes} ->
          verify_stored(binding_set)
          {:ok, binding_set}

        {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
          {:error, changeset}

        {:error, _operation, reason, _changes_so_far} ->
          {:error, reason}
      end
    end
  end

  defp storage_for(%BindingSet{} = binding_set, %{binding_set: planned, storage: storage}) do
    if planned === binding_set, do: storage, else: plan_storage(binding_set)
  end

  defp storage_for(%BindingSet{} = binding_set, nil), do: plan_storage(binding_set)

  @spec persist_packet_definition(PacketDefinition.t()) ::
          {:ok, PacketDefinition.t()} | {:error, term()}
  def persist_packet_definition(%PacketDefinition{} = packet_definition) do
    case PacketDefinitions.persist(Repo, packet_definition) do
      {:ok, _row} -> {:ok, packet_definition}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec persist_packet_definition(binary(), PacketDefinition.t()) ::
          {:ok, PacketDefinition.t()} | {:error, term()}
  def persist_packet_definition(organization_id, %PacketDefinition{} = packet_definition)
      when is_binary(organization_id) do
    with {:ok, scoped_packet_definition} <-
           put_packet_definition_scope(packet_definition, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_packet_definition.organization_id,
             scoped_packet_definition.mission_id
           ),
         {:ok, _persisted_packet_definition} <-
           persist_packet_definition(scoped_packet_definition) do
      {:ok, scoped_packet_definition}
    end
  end

  @spec fetch_binding_set(binary(), binary(), pos_integer()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_binding_set(mission_id, binding_set_id, version)
      when is_binary(mission_id) and is_binary(binding_set_id) and is_integer(version) and
             version > 0 do
    binding_set_row =
      BindingSetRow
      |> where(
        [binding_set_row],
        binding_set_row.mission_id == ^mission_id and
          binding_set_row.binding_set_id == ^binding_set_id and
          binding_set_row.version == ^version
      )
      |> Repo.one()

    case binding_set_row do
      nil -> {:error, :binding_set_not_found}
      %BindingSetRow{} = row -> hydrate_binding_set(row)
    end
  end

  @spec fetch_binding_set(binary(), binary(), binary(), pos_integer()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_binding_set(organization_id, mission_id, binding_set_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) and
             is_integer(version) and version > 0 do
    organization_id
    |> binding_set_row_for_org(mission_id, binding_set_id, version)
    |> hydrate_binding_set_row()
  end

  @spec fetch_latest_binding_set(binary(), binary()) :: {:ok, BindingSet.t()} | {:error, term()}
  def fetch_latest_binding_set(mission_id, binding_set_id)
      when is_binary(mission_id) and is_binary(binding_set_id) do
    binding_set_row =
      BindingSetRow
      |> where(
        [binding_set_row],
        binding_set_row.mission_id == ^mission_id and
          binding_set_row.binding_set_id == ^binding_set_id
      )
      |> order_by([binding_set_row], desc: binding_set_row.version)
      |> limit(1)
      |> Repo.one()

    case binding_set_row do
      nil -> {:error, :binding_set_not_found}
      %BindingSetRow{} = row -> hydrate_binding_set(row)
    end
  end

  @spec fetch_latest_binding_set(binary(), binary(), binary()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_latest_binding_set(organization_id, mission_id, binding_set_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) do
    binding_set_row =
      BindingSetRow
      |> where(
        [binding_set_row],
        binding_set_row.organization_id == ^organization_id and
          binding_set_row.mission_id == ^mission_id and
          binding_set_row.binding_set_id == ^binding_set_id
      )
      |> order_by([binding_set_row], desc: binding_set_row.version)
      |> limit(1)
      |> Repo.one()

    case binding_set_row do
      nil -> {:error, :binding_set_not_found}
      %BindingSetRow{} = row -> hydrate_binding_set(row)
    end
  end

  @doc """
  The highest stored version of the binding set, or nil when there is none: what the next version
  numbers from. One row; the set is not expanded or hashed (QA-14501: the review read and hashed
  the whole fleet's set for this number).
  """
  @spec latest_binding_set_version(binary(), binary(), binary()) :: pos_integer() | nil
  def latest_binding_set_version(organization_id, mission_id, binding_set_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) do
    Repo.one(
      from(row in BindingSetRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.binding_set_id == ^binding_set_id,
        select: max(row.version)
      )
    )
  end

  @spec persist_derived_definition(DerivedTelemetryDefinition.t()) ::
          {:ok, DerivedTelemetryDefinition.t()} | {:error, term()}
  defdelegate persist_derived_definition(definition), to: DerivedDefinitions, as: :persist

  defdelegate append_derived_definition(org, mission, attrs, expected_version),
    to: DerivedDefinitions,
    as: :append

  defdelegate list_derived_definitions(mission), to: DerivedDefinitions, as: :list
  defdelegate list_derived_definitions(org, mission), to: DerivedDefinitions, as: :list

  defdelegate retire_derived_definition(org, mission, id, actor_id),
    to: DerivedDefinitions,
    as: :retire

  defdelegate derived_point_used?(org, mission, point_id),
    to: DerivedDefinitions,
    as: :point_used?

  defdelegate derived_definitions_page(org, mission, opts), to: DerivedDefinitions, as: :page

  defdelegate derived_definition_history(org, mission, id, page),
    to: DerivedDefinitions,
    as: :history

  defdelegate fetch_derived_definition(org, mission, id, version),
    to: DerivedDefinitions,
    as: :fetch

  defp validate_binding_set(
         %BindingSet{
           mission_id: mission_id,
           rules: rules,
           capability_instances: capability_instances
         } = binding_set
       )
       when is_binary(mission_id) and mission_id != "" and is_list(rules) and
              is_list(capability_instances) do
    definition_registry = DefinitionRegistry.default()
    # The mission's source endpoints these instances and rules name, read once for the whole set:
    # a fleet generation checked each one with its own query (20 per spacecraft on dev's catalog,
    # step 4, 11-15).
    known = SourceEndpoints.existing_refs(mission_id, source_endpoint_refs(binding_set))

    with {:ok, capability_instances_by_id} <-
           validate_capability_instances(
             capability_instances,
             {mission_id, known},
             definition_registry
           ),
         :ok <-
           validate_binding_rules(
             rules,
             {mission_id, known},
             capability_instances_by_id,
             definition_registry
           ) do
      validate_binding_set_instances(binding_set, capability_instances_by_id)
    end
  end

  defp validate_binding_set(%BindingSet{}), do: {:error, :missing_mission_id}

  defp source_endpoint_refs(%BindingSet{capability_instances: instances, rules: rules}) do
    (Enum.map(instances, & &1.source_endpoint_ref) ++
       Enum.map(rules, &BindingRule.source_endpoint_ref/1))
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp binding_set_row_for_org(organization_id, mission_id, binding_set_id, version) do
    BindingSetRow
    |> where(
      [binding_set_row],
      binding_set_row.organization_id == ^organization_id and
        binding_set_row.mission_id == ^mission_id and
        binding_set_row.binding_set_id == ^binding_set_id and
        binding_set_row.version == ^version
    )
    |> Repo.one()
  end

  defp hydrate_binding_set_row(nil), do: {:error, :binding_set_not_found}
  defp hydrate_binding_set_row(%BindingSetRow{} = row), do: hydrate_binding_set(row)

  defp validate_capability_instances(capability_instances, scope, definition_registry)
       when is_list(capability_instances) do
    Enum.reduce_while(capability_instances, {:ok, %{}}, fn
      %CapabilityInstance{} = capability_instance, {:ok, acc} ->
        reduce_capability_instance_validation(
          capability_instance,
          scope,
          definition_registry,
          acc
        )
    end)
  end

  defp reduce_capability_instance_validation(
         %CapabilityInstance{} = capability_instance,
         scope,
         definition_registry,
         acc
       ) do
    if Map.has_key?(acc, capability_instance.capability_instance_id) do
      {:halt,
       {:error, {:duplicate_capability_instance_id, capability_instance.capability_instance_id}}}
    else
      case validate_capability_instance(capability_instance, scope, definition_registry) do
        {:ok, %CapabilityInstance{} = resolved_capability_instance} ->
          {:cont,
           {:ok,
            Map.put(
              acc,
              resolved_capability_instance.capability_instance_id,
              resolved_capability_instance
            )}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end
  end

  defp validate_capability_instance(
         %CapabilityInstance{} = capability_instance,
         {mission_id, _known} = scope,
         definition_registry
       ) do
    with :ok <- validate_capability_instance_scope(capability_instance, scope),
         {:ok, resolved_capability_instance} <-
           resolve_capability_instance_configuration(capability_instance, mission_id),
         true <- is_atom(resolved_capability_instance.family_key),
         validation_context <-
           ValidationContext.new(%{
             mission_id: mission_id,
             target_scope: resolved_capability_instance.target_scope,
             metadata: %{source_endpoint_ref: resolved_capability_instance.source_endpoint_ref}
           }),
         :ok <-
           DefinitionRegistry.validate_capability_instance(
             definition_registry,
             resolved_capability_instance,
             validation_context
           ) do
      {:ok, resolved_capability_instance}
    else
      {:error, reason} -> {:error, reason}
      false -> {:error, :missing_capability_family}
    end
  end

  defp validate_binding_rules(rules, scope, capability_instances_by_id, definition_registry)
       when is_list(rules) and is_map(capability_instances_by_id) do
    Enum.reduce_while(rules, :ok, fn %BindingRule{} = rule, :ok ->
      case validate_binding_rule(
             rule,
             scope,
             capability_instances_by_id,
             definition_registry
           ) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp validate_binding_rule(
         %BindingRule{} = binding_rule,
         {mission_id, _known} = scope,
         capability_instances_by_id,
         definition_registry
       ) do
    with :ok <- validate_binding_rule_scope(binding_rule, scope),
         {:ok, resolved_binding_rule, resolved_capability_instance} <-
           resolve_binding_rule(
             binding_rule,
             capability_instances_by_id,
             mission_id
           ) do
      validation_context =
        ValidationContext.new(%{
          mission_id: mission_id,
          target_scope: resolved_capability_instance.target_scope,
          input_stage: binding_rule_input_stage(resolved_binding_rule),
          metadata: %{
            apid: BindingRule.apid(resolved_binding_rule),
            source_endpoint_ref:
              BindingRule.source_endpoint_ref(resolved_binding_rule) ||
                resolved_capability_instance.source_endpoint_ref
          }
        })

      DefinitionRegistry.validate_binding_rule(
        definition_registry,
        resolved_binding_rule,
        validation_context
      )
    end
  end

  defp validate_binding_set_instances(%BindingSet{rules: rules}, capability_instances_by_id)
       when is_map(capability_instances_by_id) do
    Enum.reduce_while(rules, :ok, fn %BindingRule{} = rule, :ok ->
      case Map.fetch(capability_instances_by_id, BindingRule.capability_instance_id(rule)) do
        {:ok, _capability_instance} ->
          {:cont, :ok}

        :error ->
          {:halt,
           {:error, {:unknown_capability_instance, BindingRule.capability_instance_id(rule)}}}
      end
    end)
  end

  defp referenced_packet_definitions(capability_instances) when is_list(capability_instances) do
    capability_instances
    |> Enum.reduce_while({:ok, %{}}, fn
      %CapabilityInstance{} = capability_instance, {:ok, acc} ->
        reduce_referenced_packet_definition(capability_instance, acc)
    end)
    |> case do
      {:ok, packet_definitions_by_key} ->
        {:ok, Map.values(packet_definitions_by_key)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp reduce_referenced_packet_definition(%CapabilityInstance{} = capability_instance, acc) do
    case {CapabilityInstance.capability_config(capability_instance),
          CapabilityInstance.configuration(capability_instance)} do
      {%CapabilityConfig{config_type: :none}, _configuration} ->
        {:cont, {:ok, acc}}

      {nil, nil} ->
        {:cont, {:ok, acc}}

      {%CapabilityConfig{config_type: :governed_packet_definition},
       %PacketDefinition{} = packet_definition} ->
        key = packet_definition_key(packet_definition)
        {:cont, {:ok, Map.put_new(acc, key, packet_definition)}}

      {%CapabilityConfig{config_type: :governed_packet_definition}, nil} ->
        {:cont, {:ok, acc}}

      {%CapabilityConfig{config_type: :inline}, _configuration} ->
        {:cont, {:ok, acc}}

      {_capability_config, configuration} ->
        {:halt, {:error, {:unsupported_handler_configuration, configuration}}}
    end
  end

  # #447: a membership version expands to the rows the rows form stores, and must hash as it was
  # stored (api-ops): a different expansion is an error, never a different set.
  defp hydrate_binding_set(%BindingSetRow{storage_form: "membership"} = binding_set_row) do
    with {:ok, {capability_instance_rows, binding_rule_rows}} <-
           BindingSetStorage.load(binding_set_row),
         {:ok, binding_set} <-
           hydrate_rows(binding_set_row, capability_instance_rows, binding_rule_rows) do
      if BindingSetHash.content_sha256(binding_set) == binding_set_row.content_sha256,
        do: {:ok, binding_set},
        else: {:error, :binding_set_expansion_mismatch}
    end
  end

  defp hydrate_binding_set(%BindingSetRow{} = binding_set_row) do
    capability_instance_rows =
      CapabilityInstanceRow
      |> where(
        [capability_instance_row],
        capability_instance_row.binding_set_row_id == ^binding_set_row.id
      )
      |> Repo.all()

    binding_rule_rows =
      BindingRuleRow
      |> where([binding_rule_row], binding_rule_row.binding_set_row_id == ^binding_set_row.id)
      |> Repo.all()

    hydrate_rows(binding_set_row, capability_instance_rows, binding_rule_rows)
  end

  defp hydrate_rows(
         %BindingSetRow{} = binding_set_row,
         capability_instance_rows,
         binding_rule_rows,
         preloaded_packets \\ nil
       ) do
    # Bytewise, not by the database's text collation: the hydrated set is hashed (#56).
    capability_instance_rows = Enum.sort_by(capability_instance_rows, & &1.capability_instance_id)
    # Priority, then id bytewise: the evaluation order and the hash mustn't follow the collation.
    binding_rule_rows = Enum.sort_by(binding_rule_rows, &{&1.priority, &1.binding_rule_id})

    with {:ok, packet_definitions_by_key} <-
           packet_definitions(preloaded_packets, capability_instance_rows),
         {:ok, capability_instances} <-
           hydrate_capability_instances(capability_instance_rows, packet_definitions_by_key),
         capability_instances_by_id <-
           Map.new(capability_instances, fn %CapabilityInstance{} = capability_instance ->
             {capability_instance.capability_instance_id, capability_instance}
           end),
         {:ok, rules} <- hydrate_binding_rules(binding_rule_rows, capability_instances_by_id) do
      {:ok,
       %BindingSet{
         binding_set_id: binding_set_row.binding_set_id,
         organization_id: binding_set_row.organization_id,
         mission_id: binding_set_row.mission_id,
         version: binding_set_row.version,
         capability_instances: capability_instances,
         rules: rules
       }}
    end
  end

  defp packet_definitions(nil, capability_instance_rows),
    do: fetch_capability_instance_packet_definitions(capability_instance_rows)

  defp packet_definitions(preloaded, _capability_instance_rows), do: {:ok, preloaded}

  ## #450: the runtime's read of a version

  @doc """
  The binding set for a runtime admission, named by the hash the caller expects (the activation's):
  a membership version comes back as a `BindingSetMembership` built from its templates and members
  without hydrating the cross product; a rows version (the fallback for a set that doesn't
  compress, #447, and versions stored before it) as the hydrated set, held to the same hash.

  A membership version is admitted only if all of this holds, otherwise the read is refused (closed,
  with the reason, never a fallback): its stored `content_sha256` is the expected one
  (`{:mission_runtime_spec_mismatch, :binding_set_content_sha256}`), its members are exactly what
  was written with it (`:binding_set_members_mismatch`), every artifact it names exists
  (`{:binding_artifact_missing, sha}`) and still hashes to its key (`{:binding_artifact_tampered,
  sha}`). The expansion of the whole is not re-hashed here: it is a function of those, and the
  storage's write guard and the test verifier prove it equals the rows expansion (#447).
  """
  @spec fetch_binding_set_for_runtime(binary(), binary(), binary(), pos_integer(), binary()) ::
          {:ok, BindingSet.t() | Membership.t()} | {:error, term()}
  def fetch_binding_set_for_runtime(
        organization_id,
        mission_id,
        binding_set_id,
        version,
        expected_sha256
      )
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) and
             is_integer(version) and version > 0 and is_binary(expected_sha256) do
    case binding_set_row_for_org(organization_id, mission_id, binding_set_id, version) do
      nil -> {:error, :binding_set_not_found}
      %BindingSetRow{storage_form: "membership"} = row -> membership_index(row, expected_sha256)
      %BindingSetRow{} = row -> rows_set(row, expected_sha256)
    end
  end

  @doc """
  The distinct packet definitions a version's instances reference, for the reads that describe
  the active set (the point catalog) and do not build, approve, admit, run or replay it.

  A membership version is read as `fetch_binding_set_for_runtime/5` reads it, without expanding
  the 5,000 instances of a 500-spacecraft set or hashing the result (QA-1901, ~2 s of ~3 s):
  its members are exactly what was written with it (`:binding_set_members_mismatch`) and every
  artifact it names exists and still hashes to its key (`{:binding_artifact_missing, sha}`,
  `{:binding_artifact_tampered, sha}`), then one sample expansion per template names the
  packet definitions. These reads skip the recompute of the whole expansion on purpose: members,
  artifacts and packet definitions are immutable (triggers) and re-verified here, and the
  recompute with today's code stays at write (`plan_membership/2`), admit, run and replay
  (CB-9, DEC-R2-1), the same argument `fetch_binding_set_for_runtime/5` makes. A rows version has
  no hash on read and is hydrated as before.
  """
  @spec fetch_binding_set_packets(binary(), binary(), binary(), pos_integer()) ::
          {:ok, [PacketDefinition.t()]} | {:error, term()}
  def fetch_binding_set_packets(organization_id, mission_id, binding_set_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) and
             is_integer(version) and version > 0 do
    case binding_set_row_for_org(organization_id, mission_id, binding_set_id, version) do
      nil ->
        {:error, :binding_set_not_found}

      %BindingSetRow{storage_form: "membership"} = row ->
        with {:ok, %{members: members, templates: templates}} <- BindingSetStorage.load_parts(row),
             {:ok, packets} <- packets_of(members, templates) do
          {:ok, packets |> Map.values() |> Enum.sort_by(&{&1.packet_definition_id, &1.version})}
        end

      %BindingSetRow{} = row ->
        with {:ok, %BindingSet{} = set} <- hydrate_binding_set(row) do
          {:ok, distinct_packets(set)}
        end
    end
  end

  @doc """
  One source endpoint's slice of a version: its capability instances and the rules that name them,
  hydrated as a full read hydrates them, without expanding or hashing the other endpoints' (QA-3401).

  What a read of "which applications does this endpoint carry" needs, such as a dashboard widget
  scoped to one endpoint. A membership version loads the one member and its artifact, after the
  checks `fetch_binding_set_packets/4` makes (members exactly as written, artifact present and
  intact); the whole expansion is not recomputed, for the reason given there (DEC-R2-1). A rows
  version selects the endpoint's rows. An endpoint the version does not carry has no instances and
  no rules.
  """
  @spec fetch_binding_set_for_endpoint(binary(), binary(), binary(), pos_integer(), binary()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_binding_set_for_endpoint(
        organization_id,
        mission_id,
        binding_set_id,
        version,
        endpoint
      )
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) and
             is_integer(version) and version > 0 and is_binary(endpoint) do
    case binding_set_row_for_org(organization_id, mission_id, binding_set_id, version) do
      nil -> {:error, :binding_set_not_found}
      %BindingSetRow{} = row -> endpoint_slice(row, endpoint)
    end
  end

  defp endpoint_slice(%BindingSetRow{storage_form: "membership"} = row, endpoint) do
    with {:ok, %{members: members, templates: templates}} <-
           BindingSetStorage.load_endpoint_parts(row, endpoint),
         {:ok, {instance_rows, rule_rows}} <- BindingSetStorage.expand(templates, members) do
      hydrate_rows(row, instance_rows, rule_rows)
    end
  end

  defp endpoint_slice(%BindingSetRow{} = row, endpoint) do
    instance_rows =
      Repo.all(
        from(instance in CapabilityInstanceRow,
          where:
            instance.binding_set_row_id == ^row.id and instance.source_endpoint_ref == ^endpoint
        )
      )

    ids = Enum.map(instance_rows, & &1.capability_instance_id)

    rule_rows =
      Repo.all(
        from(rule in BindingRuleRow,
          where: rule.binding_set_row_id == ^row.id and rule.capability_instance_id in ^ids
        )
      )

    hydrate_rows(row, instance_rows, rule_rows)
  end

  defp distinct_packets(%BindingSet{capability_instances: instances}) do
    for(
      %CapabilityInstance{runtime_configuration: %PacketDefinition{} = packet} <- instances,
      do: packet
    )
    |> Enum.uniq_by(&{&1.packet_definition_id, &1.version})
    |> Enum.sort_by(&{&1.packet_definition_id, &1.version})
  end

  # The rows form is the fallback for a set that doesn't compress (#447). It stores no hash, so
  # its hydrated set is hashed and held to the caller's, as the spec would have.
  defp rows_set(%BindingSetRow{} = row, expected_sha256) do
    with {:ok, %BindingSet{} = set} <- hydrate_binding_set(row) do
      if BindingSetHash.content_sha256(set) == expected_sha256,
        do: {:ok, set},
        else: {:error, {:mission_runtime_spec_mismatch, :binding_set_content_sha256}}
    end
  end

  defp membership_index(%BindingSetRow{content_sha256: expected} = row, expected) do
    with {:ok, %{members: members, templates: templates}} <- BindingSetStorage.load_parts(row),
         {:ok, packets} <- packets_of(members, templates) do
      {:ok,
       %Membership{
         shell: shell(row),
         content_sha256: expected,
         members: Map.new(members, &{&1.source_endpoint_ref, &1.sha}),
         templates: templates,
         packets: packets,
         expand_member: &__MODULE__.expand_member/2,
         expand_all: &__MODULE__.expand_all/1
       }}
    end
  end

  defp membership_index(%BindingSetRow{}, _expected),
    do: {:error, {:mission_runtime_spec_mismatch, :binding_set_content_sha256}}

  defp shell(%BindingSetRow{} = row),
    do: %BindingSet{
      binding_set_id: row.binding_set_id,
      organization_id: row.organization_id,
      mission_id: row.mission_id,
      version: row.version,
      capability_instances: [],
      rules: []
    }

  # The packet definitions every template references, read once: one expansion per template (any
  # one of its endpoints) is enough to see which definitions its instances name, because the
  # endpoint fills `source_endpoint_ref` and the ids only, never a packet reference (compression
  # replaces it in exactly those fields and refuses a template it appears elsewhere in).
  defp packets_of(members, templates) do
    sample =
      members |> Enum.uniq_by(& &1.sha) |> Enum.map(&Map.take(&1, [:sha, :source_endpoint_ref]))

    with {:ok, {instance_rows, _rule_rows}} <- BindingSetStorage.expand(templates, sample) do
      fetch_capability_instance_packet_definitions(instance_rows)
    end
  end

  @doc false
  # One endpoint's slice of a membership set (or the mission-scoped one: endpoint nil), hydrated by
  # the same code a full read uses, from the packet definitions the index already holds.
  @spec expand_member(Membership.t(), binary() | nil) :: BindingSet.t()
  def expand_member(%Membership{} = index, endpoint) do
    case Map.fetch(index.members, endpoint) do
      {:ok, sha} -> expand_members(index, [%{sha: sha, source_endpoint_ref: endpoint}])
      :error -> index.shell
    end
  end

  @doc false
  # The whole membership set, as `fetch_binding_set` hydrates it (explicit inspection and replay).
  @spec expand_all(Membership.t()) :: BindingSet.t()
  def expand_all(%Membership{} = index) do
    expand_members(
      index,
      Enum.map(index.members, fn {endpoint, sha} -> %{sha: sha, source_endpoint_ref: endpoint} end)
    )
  end

  # Safe to match `{:ok, _}` only because a Membership exists only after `fetch_binding_set_for_runtime`
  # checked its parts (members, artifacts and their hashes) and loaded its packet definitions: never
  # call this on parts that were not admitted.
  defp expand_members(%Membership{shell: shell} = index, members) do
    row = %BindingSetRow{
      binding_set_id: shell.binding_set_id,
      organization_id: shell.organization_id,
      mission_id: shell.mission_id,
      version: shell.version
    }

    {:ok, {instance_rows, rule_rows}} = BindingSetStorage.expand(index.templates, members)
    {:ok, set} = hydrate_rows(row, instance_rows, rule_rows, index.packets)
    set
  end

  ## #447: binding-set storage form

  # Runs inside the persist transaction, after the packet definitions are written, so both forms
  # hydrate exactly as a read will. The guard (api-ops): the rows the membership form expands to,
  # through the storage codec, equal the rows the rows form stores, and both hydrate to the same
  # content_sha256. Anything else stores rows, with a log line and a telemetry count.
  defp plan_storage(%BindingSet{} = binding_set) do
    # The row takes its organization from the mission when the set doesn't carry one
    # (OrganizationScope), and a read hydrates with the row's: the guard uses the same.
    organization_id =
      binding_set.organization_id ||
        OrganizationScope.organization_id_for_mission(binding_set.mission_id)

    if is_binary(organization_id),
      do: plan_membership(binding_set, organization_id),
      else: unscoped(binding_set)
  end

  # A version with no organization (its mission has no row) can't have tenant-scoped artifacts,
  # so it stays rows. Not a guard failure: every product path persists through
  # persist_binding_set/2, which requires the mission in its organization first.
  defp unscoped(%BindingSet{} = binding_set) do
    Logger.debug(
      "binding set #{binding_set.binding_set_id} v#{binding_set.version} has no organization; stored as rows"
    )

    :rows
  end

  defp plan_membership(%BindingSet{} = binding_set, organization_id) do
    shell = %BindingSetRow{
      binding_set_id: binding_set.binding_set_id,
      organization_id: organization_id,
      mission_id: binding_set.mission_id,
      version: binding_set.version
    }

    with {:ok, instance_rows, rule_rows} <- GovernancePersistence.binding_rows(binding_set),
         {instances, rules} = reference = BindingSetStorage.as_stored(instance_rows, rule_rows),
         {:ok, artifacts, members} <- BindingSetStorage.compress(instances, rules),
         templates = Map.new(artifacts, &{&1.sha, BindingSetStorage.codec(&1.template)}),
         {:ok, {expanded_instances, expanded_rules}} <-
           BindingSetStorage.expand(templates, members),
         true <-
           BindingSetStorage.as_stored(expanded_instances, expanded_rules) == reference ||
             {:error, :rows_differ},
         # The rows form is not hydrated and hashed as well: the check above has just shown the
         # expansion's rows equal to it in every column a row stores (`as_stored/2`), and the set a
         # row hydrates to is a function of those columns and the packet definitions (QA-14501: it was
         # hydrated and hashed twice on every review).
         {:ok, by_membership} <- hydrate_rows(shell, expanded_instances, expanded_rules) do
      {:membership, artifacts, members, BindingSetHash.content_sha256(by_membership)}
    else
      {:error, reason} -> fallback(binding_set, reason)
    end
  end

  # A test-only seam (config/test.exs sets it; dev and prod never do): after every persist, the
  # configured verifier reads the version back and compares it with its rows-form expansion, so
  # every path that writes a binding set is checked against the old expansion, not a sample.
  defp verify_stored(%BindingSet{} = binding_set) do
    case Application.get_env(:cadence_fleet, :binding_set_storage_verifier) do
      nil -> :ok
      verifier -> verifier.verify(binding_set)
    end
  end

  @doc false
  # The set as the rows form would hydrate it (the pre-#447 expansion): the reference a
  # membership read must equal. For the storage verifier only.
  @spec rows_expansion(BindingSet.t()) :: {:ok, BindingSet.t()} | {:error, term()}
  def rows_expansion(%BindingSet{} = binding_set) do
    shell = %BindingSetRow{
      binding_set_id: binding_set.binding_set_id,
      organization_id: binding_set.organization_id,
      mission_id: binding_set.mission_id,
      version: binding_set.version
    }

    with {:ok, instance_rows, rule_rows} <- GovernancePersistence.binding_rows(binding_set) do
      hydrate_rows(shell, instance_rows, rule_rows)
    end
  end

  defp fallback(%BindingSet{} = binding_set, reason) do
    metadata = %{
      organization_id: binding_set.organization_id,
      mission_id: binding_set.mission_id,
      binding_set_id: binding_set.binding_set_id,
      version: binding_set.version,
      reason: reason
    }

    # Domain: a fallback is a bug to look at, not a normal path. An error line and a count in
    # production (the apply must not fail for it); a raise under test (`raise_on_fallback`, set in
    # config/test.exs), so no suite passes through a fallback unseen (mission-model, #447).
    Logger.error("binding set stored as rows, not membership (#447): #{inspect(metadata)}")

    :telemetry.execute(
      [:cadence, :governance, :binding_set_storage, :fallback],
      %{count: 1},
      metadata
    )

    if Application.get_env(:cadence_fleet, :binding_set_storage_raise_on_fallback, false),
      do: raise("binding set stored as rows, not membership (#447): #{inspect(metadata)}")

    :rows
  end

  defp storage_attrs({:membership, _artifacts, members, sha}),
    do:
      Map.merge(
        %{storage_form: "membership", content_sha256: sha},
        BindingSetStorage.members_digest(members)
      )

  defp storage_attrs(:rows), do: %{storage_form: "rows"}

  defp existing_version(repo, %BindingSet{} = binding_set) do
    repo.get_by(BindingSetRow,
      mission_id: binding_set.mission_id,
      binding_set_id: binding_set.binding_set_id,
      version: binding_set.version
    )
  end

  # A new version is written in its planned form. An existing membership version is immutable: the
  # same content (the plan hashes as stored) is a no-op, anything else is refused, and nothing is
  # written either way. An existing rows version keeps today's idempotent row inserts.
  defp persist_binding_rows(repo, %{existing: nil, binding_set_row: row, storage: storage}, set) do
    case {row.storage_form, storage} do
      # The row may be another transaction's that won the insert: fill it only if it's this content.
      {"membership", {:membership, artifacts, members, sha}} when sha == row.content_sha256 ->
        BindingSetStorage.insert(repo, row, artifacts, members)

      {"rows", _storage} ->
        persist_rows(repo, row, set)

      {_form, _storage} ->
        {:error, :binding_set_version_changed}
    end
  end

  defp persist_binding_rows(
         _repo,
         %{existing: %BindingSetRow{storage_form: "membership"} = row, storage: storage},
         _set
       ) do
    case storage do
      {:membership, _artifacts, _members, sha} when sha == row.content_sha256 -> {:ok, :unchanged}
      _other -> {:error, :binding_set_version_changed}
    end
  end

  defp persist_binding_rows(repo, %{binding_set_row: row}, set), do: persist_rows(repo, row, set)

  defp persist_rows(repo, %BindingSetRow{} = row, %BindingSet{} = binding_set) do
    with {:ok, _instances} <-
           GovernancePersistence.persist_capability_instances(
             repo,
             row,
             binding_set.capability_instances
           ) do
      GovernancePersistence.persist_binding_rules(
        repo,
        row,
        binding_set.rules,
        binding_set.capability_instances
      )
    end
  end

  @doc """
  The dev check for #447 (qa runs it in a slot; read-only): every stored version of the mission,
  hydrated through its own form, with its `content_sha256`. A membership version is `ok?` when it
  hashes as stored; a rows version is `ok?` when it would compress and expand to the same hash.
  """
  @spec verify_binding_set_storage(binary(), binary()) :: [map()]
  def verify_binding_set_storage(organization_id, mission_id) do
    BindingSetRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> order_by([row], asc: row.binding_set_id, asc: row.version)
    |> Repo.all()
    |> Enum.map(&verify_version/1)
  end

  defp verify_version(%BindingSetRow{} = row) do
    result = %{
      binding_set_id: row.binding_set_id,
      version: row.version,
      storage_form: row.storage_form
    }

    case hydrate_binding_set(row) do
      {:ok, binding_set} ->
        sha = BindingSetHash.content_sha256(binding_set)
        Map.merge(result, %{content_sha256: sha, ok?: compresses_to?(row, binding_set, sha)})

      {:error, reason} ->
        Map.merge(result, %{content_sha256: nil, ok?: false, error: reason})
    end
  end

  defp compresses_to?(%BindingSetRow{storage_form: "membership"}, _binding_set, _sha), do: true

  defp compresses_to?(%BindingSetRow{} = row, %BindingSet{} = binding_set, sha) do
    with {:ok, instance_rows, rule_rows} <- GovernancePersistence.binding_rows(binding_set),
         {instances, rules} = BindingSetStorage.as_stored(instance_rows, rule_rows),
         {:ok, artifacts, members} <- BindingSetStorage.compress(instances, rules),
         templates = Map.new(artifacts, &{&1.sha, BindingSetStorage.codec(&1.template)}),
         {:ok, {expanded_instances, expanded_rules}} <-
           BindingSetStorage.expand(templates, members),
         {:ok, expanded} <- hydrate_rows(row, expanded_instances, expanded_rules) do
      BindingSetHash.content_sha256(expanded) == sha
    else
      _error -> false
    end
  end

  defp fetch_capability_instance_packet_definitions(capability_instance_rows) do
    packet_definition_refs =
      capability_instance_rows
      |> Enum.reduce([], fn %CapabilityInstanceRow{} = capability_instance_row, acc ->
        case capability_instance_row |> capability_config() |> packet_definition_ref() do
          nil -> acc
          ref -> [ref | acc]
        end
      end)
      |> Enum.uniq()

    PacketDefinitions.fetch_all(packet_definition_refs)
  end

  defp hydrate_capability_instances(capability_instance_rows, packet_definitions_by_key) do
    Enum.reduce_while(capability_instance_rows, {:ok, []}, fn %CapabilityInstanceRow{} =
                                                                capability_instance_row,
                                                              {:ok, acc} ->
      case to_capability_instance(capability_instance_row, packet_definitions_by_key) do
        {:ok, %CapabilityInstance{} = capability_instance} ->
          {:cont, {:ok, [capability_instance | acc]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, capability_instances} -> {:ok, Enum.reverse(capability_instances)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp hydrate_binding_rules(binding_rule_rows, capability_instances_by_id) do
    Enum.reduce_while(binding_rule_rows, {:ok, []}, fn %BindingRuleRow{} = binding_rule_row,
                                                       {:ok, acc} ->
      case to_binding_rule(binding_rule_row, capability_instances_by_id) do
        {:ok, %BindingRule{} = binding_rule} ->
          {:cont, {:ok, [binding_rule | acc]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, rules} -> {:ok, Enum.reverse(rules)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp to_capability_instance(
         %CapabilityInstanceRow{} = capability_instance_row,
         packet_definitions_by_key
       ) do
    capability_config = capability_config(capability_instance_row)

    with {:ok, runtime_configuration} <-
           resolve_capability_configuration(capability_config, packet_definitions_by_key) do
      {:ok,
       CapabilityInstance.new(%{
         capability_instance_id: capability_instance_row.capability_instance_id,
         family_key: capability_instance_row.family_key,
         target_scope: capability_instance_row.target_scope,
         source_endpoint_ref: capability_instance_row.source_endpoint_ref,
         lifecycle_state: capability_instance_row.lifecycle_state,
         capability_config: capability_config,
         runtime_configuration: runtime_configuration
       })}
    end
  end

  defp to_binding_rule(%BindingRuleRow{} = binding_rule_row, capability_instances_by_id) do
    with {:ok, %CapabilityInstance{} = capability_instance} <-
           fetch_capability_instance(
             binding_rule_row.capability_instance_id,
             capability_instances_by_id
           ) do
      {:ok,
       %BindingRule{
         binding_rule_id: binding_rule_row.binding_rule_id,
         capability_instance_id: binding_rule_row.capability_instance_id,
         handler_key: capability_instance.family_key,
         selector: to_selector(binding_rule_row),
         capability_config: capability_instance.capability_config,
         priority: binding_rule_row.priority,
         fanout_mode: String.to_existing_atom(binding_rule_row.fanout_mode),
         handler_configuration: capability_instance.runtime_configuration
       }}
    end
  end

  defp resolve_binding_rule(
         %BindingRule{} = binding_rule,
         capability_instances_by_id,
         mission_id
       ) do
    with {:ok, %CapabilityInstance{} = capability_instance} <-
           fetch_capability_instance(
             BindingRule.capability_instance_id(binding_rule),
             capability_instances_by_id
           ),
         :ok <- validate_binding_rule_instance_scope(binding_rule, capability_instance),
         {:ok, resolved_capability_instance} <-
           resolve_capability_instance_configuration(capability_instance, mission_id) do
      {:ok,
       %BindingRule{
         binding_rule
         | handler_key: resolved_capability_instance.family_key,
           capability_config: resolved_capability_instance.capability_config,
           handler_configuration: resolved_capability_instance.runtime_configuration
       }, resolved_capability_instance}
    end
  end

  defp resolve_capability_instance_configuration(
         %CapabilityInstance{} = capability_instance,
         mission_id
       ) do
    case CapabilityInstance.configuration(capability_instance) do
      nil ->
        with {:ok, runtime_configuration} <-
               load_capability_configuration(
                 CapabilityInstance.capability_config(capability_instance),
                 mission_id
               ) do
          {:ok,
           %CapabilityInstance{capability_instance | runtime_configuration: runtime_configuration}}
        end

      runtime_configuration ->
        {:ok,
         %CapabilityInstance{capability_instance | runtime_configuration: runtime_configuration}}
    end
  end

  defp fetch_capability_instance(capability_instance_id, capability_instances_by_id)
       when is_binary(capability_instance_id) and is_map(capability_instances_by_id) do
    case Map.fetch(capability_instances_by_id, capability_instance_id) do
      {:ok, %CapabilityInstance{} = capability_instance} -> {:ok, capability_instance}
      :error -> {:error, {:unknown_capability_instance, capability_instance_id}}
    end
  end

  defp resolve_capability_configuration(
         %CapabilityConfig{config_type: :none},
         _packet_definitions_by_key
       ) do
    {:ok, nil}
  end

  defp resolve_capability_configuration(
         %CapabilityConfig{config_type: :governed_packet_definition} = capability_config,
         packet_definitions_by_key
       ) do
    ref = packet_definition_ref(capability_config)

    case Map.fetch(packet_definitions_by_key, ref) do
      {:ok, packet_definition} -> {:ok, packet_definition}
      :error -> {:error, {:packet_definition_not_found, ref}}
    end
  end

  defp resolve_capability_configuration(
         %CapabilityConfig{config_type: :inline} = capability_config,
         _packet_definitions_by_key
       ) do
    {:ok, CapabilityConfig.inline_document(capability_config) || %{}}
  end

  defp load_capability_configuration(nil, _mission_id), do: {:ok, nil}

  defp load_capability_configuration(%CapabilityConfig{config_type: :none}, _mission_id),
    do: {:ok, nil}

  defp load_capability_configuration(
         %CapabilityConfig{config_type: :governed_packet_definition} = capability_config,
         mission_id
       ) do
    case packet_definition_ref(capability_config) do
      {^mission_id, _packet_definition_id, _version} = ref ->
        PacketDefinitions.fetch(ref)

      {definition_mission_id, _packet_definition_id, _version} ->
        {:error, {:packet_definition_mission_mismatch, definition_mission_id, mission_id}}

      nil ->
        {:error, {:packet_definition_not_found, nil}}
    end
  end

  defp load_capability_configuration(
         %CapabilityConfig{config_type: :inline} = capability_config,
         _mission_id
       ) do
    {:ok, CapabilityConfig.inline_document(capability_config) || %{}}
  end

  defp load_capability_configuration(%CapabilityConfig{} = capability_config, _mission_id) do
    {:error, {:unsupported_capability_config_type, capability_config.config_type}}
  end

  defp capability_config(%CapabilityInstanceRow{} = capability_instance_row) do
    CapabilityConfig.new(%{
      config_type: capability_instance_row.capability_config_type || :none,
      document: capability_instance_row.capability_config_document || %{}
    })
  end

  defp packet_definition_ref(%CapabilityConfig{} = capability_config),
    do: CapabilityConfig.packet_definition_ref(capability_config)

  defp packet_definition_key(%PacketDefinition{} = packet_definition) do
    {packet_definition.mission_id, packet_definition.packet_definition_id,
     packet_definition.version}
  end

  defp put_binding_set_scope(%BindingSet{} = binding_set, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case binding_set.organization_id do
      nil ->
        {:ok, %BindingSet{binding_set | organization_id: organization_id}}

      ^organization_id ->
        {:ok, binding_set}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          binding_set.mission_id}}
    end
  end

  defp put_packet_definition_scope(%PacketDefinition{} = packet_definition, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case packet_definition.organization_id do
      nil ->
        {:ok, %PacketDefinition{packet_definition | organization_id: organization_id}}

      ^organization_id ->
        {:ok, packet_definition}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          packet_definition.mission_id}}
    end
  end

  defp maybe_to_existing_atom(nil), do: nil
  defp maybe_to_existing_atom(value), do: String.to_existing_atom(value)

  defp binding_rule_input_stage(%BindingRule{} = binding_rule),
    do: BindingRule.packet_kind(binding_rule)

  defp validate_binding_rule_scope(%BindingRule{} = binding_rule, scope) do
    case BindingRule.target_scope(binding_rule) do
      :mission ->
        validate_mission_scope(binding_rule)

      :source_endpoint ->
        validate_source_endpoint_scope(binding_rule, scope)

      _other ->
        {:error, {:invalid_binding_rule_scope, binding_rule.selector.scope}}
    end
  end

  defp validate_capability_instance_scope(%CapabilityInstance{} = capability_instance, scope) do
    case capability_instance.target_scope do
      :mission ->
        if is_nil(capability_instance.source_endpoint_ref) do
          :ok
        else
          {:error,
           {:invalid_capability_instance_scope, capability_instance.capability_instance_id}}
        end

      :source_endpoint ->
        validate_source_endpoint_ref(
          capability_instance.source_endpoint_ref,
          scope,
          capability_instance.capability_instance_id
        )

      _other ->
        {:error, {:invalid_capability_instance_scope, capability_instance.capability_instance_id}}
    end
  end

  defp validate_mission_scope(%BindingRule{} = binding_rule) do
    if is_nil(BindingRule.source_endpoint_ref(binding_rule)) do
      :ok
    else
      {:error, {:invalid_binding_rule_scope, binding_rule.selector.scope}}
    end
  end

  defp validate_source_endpoint_scope(%BindingRule{} = binding_rule, {mission_id, known}) do
    source_endpoint_ref = BindingRule.source_endpoint_ref(binding_rule)

    if is_binary(source_endpoint_ref) and source_endpoint_ref != "" do
      if MapSet.member?(known, source_endpoint_ref),
        do: :ok,
        else: {:error, {:source_endpoint_not_found, mission_id, source_endpoint_ref}}
    else
      {:error, {:invalid_binding_rule_scope, binding_rule.selector.scope}}
    end
  end

  defp validate_source_endpoint_ref(source_endpoint_ref, {mission_id, known}, scope_id) do
    if is_binary(source_endpoint_ref) and source_endpoint_ref != "" do
      if MapSet.member?(known, source_endpoint_ref),
        do: :ok,
        else: {:error, {:source_endpoint_not_found, mission_id, source_endpoint_ref, scope_id}}
    else
      {:error, {:invalid_source_endpoint_scope, scope_id}}
    end
  end

  defp validate_binding_rule_instance_scope(
         %BindingRule{},
         %CapabilityInstance{target_scope: :mission}
       ),
       do: :ok

  defp validate_binding_rule_instance_scope(
         %BindingRule{} = binding_rule,
         %CapabilityInstance{
           target_scope: :source_endpoint,
           source_endpoint_ref: source_endpoint_ref
         }
       ) do
    if BindingRule.source_endpoint_ref(binding_rule) == source_endpoint_ref do
      :ok
    else
      {:error,
       {:binding_rule_scope_mismatch, binding_rule.binding_rule_id, binding_rule.selector.scope,
        source_endpoint_ref}}
    end
  end

  defp to_selector(%BindingRuleRow{} = binding_rule_row) do
    Selector.new(%{
      scope: selector_scope_attrs(binding_rule_row.selector_scope),
      match: selector_match_attrs(binding_rule_row.selector_match)
    })
  end

  defp selector_scope_attrs(selector_scope) when is_map(selector_scope) do
    %{
      target_scope:
        selector_scope
        |> Map.get("target_scope", Map.get(selector_scope, :target_scope))
        |> maybe_to_existing_atom(),
      source_endpoint_ref:
        Map.get(
          selector_scope,
          "source_endpoint_ref",
          Map.get(selector_scope, :source_endpoint_ref)
        )
    }
  end

  defp selector_scope_attrs(_selector_scope), do: %{}

  defp selector_match_attrs(selector_match) when is_map(selector_match) do
    %{
      packet_kind:
        selector_match
        |> Map.get("packet_kind", Map.get(selector_match, :packet_kind))
        |> maybe_to_existing_atom(),
      apid: Map.get(selector_match, "apid", Map.get(selector_match, :apid))
    }
  end

  defp selector_match_attrs(_selector_match), do: %{}
end
