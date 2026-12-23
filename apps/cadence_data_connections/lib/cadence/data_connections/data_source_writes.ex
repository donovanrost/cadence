defmodule Cadence.DataConnections.DataSourceWrites do
  @moduledoc """
  The data-source writes the console's Data Sources screens make
  (`CadenceWeb.Console.DataConnections.DataSourceWritesController`).

  Each write names its action (`"register-source"`, `"change-binding"`, ...) and takes exact,
  string-keyed params. The params are checked against the mission, and the caller authorized
  (`operate_mission` and `read_organization`), before any domain call; the action id goes into
  the payload of the record the write makes.
  """

  alias Cadence.DataConnections.DataSourceCredentials
  alias Cadence.DataConnections.DataSourceOperations, as: DataSourceControl
  alias Cadence.DataConnections.DataSources
  alias Cadence.DataConnections.ManagedResourceOperations
  alias Cadence.Flight.DataSources.{AdapterRegistry, DataBinding, DataSource}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.Contracts.Job
  alias Cadence.Platform.JSONBoundary
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Secrets

  # What a write's records name as their source (event payloads, source and credential metadata).
  @write_source "data_sources_write"

  @source_actions [
    "disable-source",
    "enable-source",
    "reconcile-tsdb-backend",
    "deprovision-tsdb-backend",
    "provision-tsdb-backend",
    "probe-source"
  ]
  @deployment_actions ["retry-deployment-run", "requeue-deployment-run"]
  @actions ["register-source", "change-binding", "rotate-source-credential"] ++
             @source_actions ++ @deployment_actions

  @display_name_max_bytes 120

  @shared_switch_keys ["reason", "expected_affected_missions", "expected_live_passes_total"]

  # No `data_source_id`: registration mints it (DataSources.new_data_source_id/0). A caller-chosen
  # id is checked against every organization's sources, which would tell whether another tenant
  # has one (#1292).
  @source_fields [
    "display_name",
    "logical_source",
    "kind",
    "isolation_level",
    "credentials_ref",
    "credential_provider",
    "endpoint_ref",
    "material_env_profile",
    "http_endpoint_env",
    "storage"
  ]

  @doc """
  Makes the data-source write `action_id` in the mission, for the scope's organization.
  `{:error, :unsupported_action}` for an action it doesn't know, `{:error, :malformed_action_input}`
  for params that aren't exactly the action's, `{:error, :scope_mismatch}` for a record outside
  the mission, before any domain call.
  """
  @spec execute(Scope.t(), binary(), binary(), map()) :: {:ok, term()} | {:error, term()}
  def execute(%Scope{organization_id: organization_id} = scope, mission_id, action_id, params)
      when is_binary(organization_id) and organization_id != "" and is_binary(mission_id) and
             mission_id != "" and action_id in @actions and is_map(params) do
    with :ok <- validate_json_params(params),
         :ok <- validate_mission_param(mission_id, params),
         {:ok, normalized} <- normalize_params(action_id, params),
         :ok <- authorize(scope, organization_id, mission_id) do
      dispatch(scope, mission_id, action_id, normalized)
    end
  end

  def execute(_scope, _mission_id, _action_id, _params), do: {:error, :unsupported_action}

  @doc """
  Whether `scope` may make a data-source write in the mission: the very check `execute/4` makes
  before it dispatches (#1160). What the console advertises as `data_sources.manage` is this, so
  it is shown only to someone whose write will pass.
  """
  @spec may_manage?(Scope.t(), binary(), binary()) :: boolean()
  def may_manage?(%Scope{} = scope, organization_id, mission_id),
    do: authorize(scope, organization_id, mission_id) == :ok

  defp validate_json_params(params) do
    if JSONBoundary.validate(params) == :ok and string_keyed?(params),
      do: :ok,
      else: {:error, :malformed_action_input}
  end

  defp string_keyed?(value) when is_map(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and string_keyed?(item) end)
  end

  defp string_keyed?(value) when is_list(value), do: Enum.all?(value, &string_keyed?/1)
  defp string_keyed?(_value), do: true

  defp validate_mission_param(mission_id, params) do
    case Map.fetch(params, "mission_id") do
      :error -> :ok
      {:ok, ^mission_id} -> :ok
      {:ok, _other} -> {:error, :scope_mismatch}
    end
  end

  defp authorize(scope, organization_id, mission_id) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: organization_id,
             mission_id: mission_id
           }) do
      Policy.authorize(scope, :read_organization, %{organization_id: organization_id})
    end
  end

  defp normalize_params(action_id, params) do
    case action_id do
      "register-source" ->
        normalize_register_source(params)

      "change-binding" ->
        normalize_change_binding(params)

      "rotate-source-credential" ->
        normalize_rotate_credential(params)

      action_id
      when action_id in [
             "disable-source",
             "enable-source",
             "reconcile-tsdb-backend",
             "deprovision-tsdb-backend",
             "provision-tsdb-backend",
             "probe-source"
           ] ->
        normalize_data_source_action(params)

      action_id when action_id in ["retry-deployment-run", "requeue-deployment-run"] ->
        normalize_deployment_action(params)

      _unknown ->
        {:error, :unsupported_action}
    end
  end

  defp normalize_register_source(params) do
    with :ok <- exact_keys(params, ["source"], ["mission_id"]),
         {:ok, source_params} <- fetch_map(params, "source"),
         # display_name is required: the id is opaque, so the name is the only one a person reads.
         :ok <- exact_keys(source_params, @source_fields, []),
         {:ok, attrs} <- parse_source(source_params) do
      {:ok, %{source: attrs}}
    end
  end

  defp normalize_change_binding(params) do
    with :ok <- exact_keys(params, ["binding"], ["mission_id"]),
         {:ok, binding_params} <- fetch_map(params, "binding"),
         :ok <-
           exact_keys(
             binding_params,
             ["binding_id", "data_source_id", "expected_data_source_id"],
             @shared_switch_keys
           ),
         {:ok, binding_id} <- required_text(binding_params, "binding_id"),
         {:ok, data_source_id} <- required_text(binding_params, "data_source_id"),
         {:ok, expected} <- required_text(binding_params, "expected_data_source_id") do
      {:ok,
       %{
         binding_id: binding_id,
         data_source_id: data_source_id,
         expected_data_source_id: expected,
         shared_switch: Map.take(binding_params, @shared_switch_keys)
       }}
    end
  end

  defp normalize_rotate_credential(params) do
    with :ok <- exact_keys(params, ["data-source-id", "credentials-ref"], ["mission_id"]),
         {:ok, data_source_id} <- required_text(params, "data-source-id"),
         {:ok, credentials_ref} <- required_text(params, "credentials-ref") do
      {:ok, %{data_source_id: data_source_id, credentials_ref: credentials_ref}}
    end
  end

  defp normalize_data_source_action(params) do
    with :ok <- exact_keys(params, ["data-source-id"], ["mission_id"]),
         {:ok, data_source_id} <- required_text(params, "data-source-id") do
      {:ok, %{data_source_id: data_source_id}}
    end
  end

  defp normalize_deployment_action(params) do
    with :ok <- exact_keys(params, ["job-id"], ["mission_id"]),
         {:ok, job_id} <- required_text(params, "job-id") do
      {:ok, %{job_id: job_id}}
    end
  end

  defp exact_keys(params, required, optional) do
    keys = Map.keys(params)
    allowed = MapSet.new(required ++ optional)

    if Enum.all?(keys, &is_binary/1) and Enum.all?(keys, &MapSet.member?(allowed, &1)) and
         Enum.all?(required, &Map.has_key?(params, &1)) do
      :ok
    else
      {:error, :malformed_action_input}
    end
  end

  defp fetch_map(params, key) do
    case Map.fetch(params, key) do
      {:ok, value} when is_map(value) -> {:ok, value}
      _other -> {:error, :malformed_action_input}
    end
  end

  defp required_text(params, key) do
    case Map.fetch(params, key) do
      {:ok, value} when is_binary(value) ->
        case String.trim(value) do
          "" -> {:error, :malformed_action_input}
          trimmed -> {:ok, trimmed}
        end

      _other ->
        {:error, :malformed_action_input}
    end
  end

  defp optional_text(params, key) do
    case Map.get(params, key) do
      nil -> {:ok, nil}
      value when is_binary(value) -> {:ok, blank_to_nil(value)}
      _other -> {:error, :malformed_action_input}
    end
  end

  defp parse_source(params) do
    with {:ok, display_name} <- parse_display_name(params),
         {:ok, logical_source, adapter_definition} <- parse_logical_source(params),
         {:ok, kind} <- parse_source_kind(params),
         {:ok, isolation_level} <- parse_isolation_level(params),
         :ok <- validate_kind_isolation(kind, isolation_level),
         {:ok, storage} <- parse_storage(params),
         {:ok, credentials_ref} <- parse_credentials_ref(params, kind),
         {:ok, credential_provider} <- optional_text(params, "credential_provider"),
         {:ok, endpoint_ref} <- optional_text(params, "endpoint_ref"),
         {:ok, material_env_profile} <- optional_text(params, "material_env_profile"),
         {:ok, http_endpoint_env} <- optional_text(params, "http_endpoint_env") do
      {:ok,
       %{
         logical_source: logical_source,
         kind: kind,
         owner: source_owner(kind),
         isolation_level: isolation_level,
         credentials_ref: credentials_ref,
         credential_provider: credential_provider,
         endpoint_ref: endpoint_ref,
         material_env_profile: material_env_profile,
         http_endpoint_env: http_endpoint_env,
         storage: storage,
         display_name: display_name,
         adapter_definition: adapter_definition
       }}
    end
  end

  defp parse_display_name(params) do
    case required_text(params, "display_name") do
      {:ok, name} when byte_size(name) <= @display_name_max_bytes -> {:ok, name}
      _blank_or_long -> {:error, :malformed_action_input}
    end
  end

  defp parse_logical_source(params) do
    case Map.get(params, "logical_source") do
      value when is_binary(value) ->
        case Enum.find(
               ExtensionPorts.source_adapters(),
               &(Atom.to_string(&1.logical_source) == value)
             ) do
          nil -> {:error, :malformed_action_input}
          definition -> {:ok, definition.logical_source, definition}
        end

      _other ->
        {:error, :malformed_action_input}
    end
  end

  defp parse_source_kind(params) do
    case Map.get(params, "kind") do
      "byo_tsdb" -> {:ok, :byo_tsdb}
      "managed_tsdb" -> {:ok, :managed_tsdb}
      _other -> {:error, :malformed_action_input}
    end
  end

  defp parse_isolation_level(params) do
    case Map.get(params, "isolation_level") do
      "shared" -> {:ok, :shared}
      "org_isolated" -> {:ok, :org_isolated}
      "mission_isolated" -> {:ok, :mission_isolated}
      "customer_owned" -> {:ok, :customer_owned}
      _other -> {:error, :malformed_action_input}
    end
  end

  defp parse_storage(params) do
    case Map.get(params, "storage") do
      "questdb" -> {:ok, :questdb}
      "postgres_projection" -> {:ok, :postgres_projection}
      _other -> {:error, :malformed_action_input}
    end
  end

  defp parse_credentials_ref(params, :byo_tsdb), do: required_text(params, "credentials_ref")
  defp parse_credentials_ref(params, :managed_tsdb), do: optional_text(params, "credentials_ref")

  defp validate_kind_isolation(:byo_tsdb, isolation_level)
       when isolation_level in [:customer_owned, :org_isolated, :mission_isolated],
       do: :ok

  defp validate_kind_isolation(:byo_tsdb, _isolation_level),
    do: {:error, :malformed_action_input}

  defp validate_kind_isolation(:managed_tsdb, :customer_owned),
    do: {:error, :malformed_action_input}

  defp validate_kind_isolation(:managed_tsdb, _isolation_level), do: :ok

  defp dispatch(scope, mission_id, "register-source" = action_id, %{source: attrs}),
    do: register_source(scope, mission_id, action_id, attrs)

  defp dispatch(
         scope,
         mission_id,
         "change-binding" = action_id,
         %{binding_id: binding_id, data_source_id: data_source_id} = params
       ) do
    change_binding(
      scope,
      mission_id,
      action_id,
      binding_id,
      {params.expected_data_source_id, data_source_id},
      Map.get(params, :shared_switch, %{})
    )
  end

  defp dispatch(
         scope,
         mission_id,
         "rotate-source-credential" = action_id,
         %{data_source_id: data_source_id, credentials_ref: credentials_ref}
       ) do
    rotate_source_credential(scope, mission_id, action_id, data_source_id, credentials_ref)
  end

  defp dispatch(scope, mission_id, action_id, %{data_source_id: data_source_id})
       when action_id in @source_actions,
       do: source_action(scope, mission_id, action_id, data_source_id)

  defp dispatch(scope, mission_id, action_id, %{job_id: job_id})
       when action_id in @deployment_actions,
       do: deployment_action(scope, mission_id, action_id, job_id)

  # The id is minted here, opaque, so nothing the caller sees depends on what other organizations
  # registered (#1292); register_data_source/2 never overwrites an existing source.
  defp register_source(scope, mission_id, action_id, attrs) do
    organization_id = scope.organization_id
    attrs = Map.put(attrs, :data_source_id, DataSources.new_data_source_id())
    source = data_source(attrs, organization_id, mission_id)
    payload = action_payload(action_id)

    with :ok <- env_scope(attrs, organization_id),
         :ok <- maybe_register_credentials(attrs, organization_id, mission_id, payload, scope) do
      DataSources.register_data_source(source, actor_id: actor_id(scope), payload: payload)
    end
  end

  # What the source names for the env backend is scoped to its organization (EnvBackend): an
  # endpoint variable it may use, and no other organization's configured material profile. Said
  # on save, not at the first probe.
  defp env_scope(attrs, organization_id) do
    cond do
      is_binary(attrs.http_endpoint_env) and
          not Secrets.env_name_allowed?(attrs.http_endpoint_env, organization_id) ->
        {:error, :env_credential_name_not_allowed}

      not Secrets.env_profile_allowed?(attrs.material_env_profile, organization_id) ->
        {:error, :env_material_profile_not_allowed}

      not Secrets.env_profile_allowed?(attrs.credentials_ref, organization_id) ->
        {:error, :env_material_profile_not_allowed}

      true ->
        :ok
    end
  end

  defp maybe_register_credentials(
         %{credentials_ref: nil},
         _organization_id,
         _mission_id,
         _payload,
         _scope
       ),
       do: :ok

  defp maybe_register_credentials(attrs, organization_id, mission_id, payload, scope) do
    # Looked up in this organization only (#1295): another tenant's reference of the same name is
    # a different reference, and nothing here depends on it.
    case DataSourceCredentials.fetch_reference(organization_id, attrs.credentials_ref) do
      {:ok, _reference} ->
        :ok

      {:error, :credential_reference_not_found} ->
        credential_attrs = %{
          credentials_ref: attrs.credentials_ref,
          organization_id: organization_id,
          mission_id: mission_id,
          data_source_id: attrs.data_source_id,
          owner: attrs.owner,
          kind: credential_kind(attrs.kind),
          provider: attrs.credential_provider,
          metadata:
            compact(%{
              storage: attrs.storage,
              registered_by: @write_source,
              endpoint_ref: attrs.endpoint_ref,
              material_env_profile: attrs.material_env_profile,
              http_endpoint_env: attrs.http_endpoint_env
            }),
          payload: payload
        }

        case DataSourceCredentials.register_reference(credential_attrs,
               actor_id: actor_id(scope)
             ) do
          {:ok, _reference, _event} -> :ok
          {:error, reason} -> {:error, reason}
        end
    end
  end

  # The registered `Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard`: the Workspace decides
  # who a platform-wide switch moves; this write names no implementation.
  defp switch_guard, do: Application.fetch_env!(:cadence_data_connections, :switch_guard)

  defp change_binding(
         scope,
         mission_id,
         action_id,
         binding_id,
         {expected, data_source_id},
         shared_switch
       ) do
    organization_id = scope.organization_id

    with {:ok, binding} <- scoped_binding(organization_id, mission_id, binding_id),
         :ok <- writable(scope, binding),
         :ok <- expected_source?(binding, expected),
         :ok <- different_source?(binding, data_source_id),
         {:ok, source} <- scoped_source(organization_id, mission_id, data_source_id),
         :ok <- compatible_source?(source, binding),
         :ok <- shared_target?(source, binding) do
      if switch_guard().shared?(binding),
        do: switch_shared_binding(scope, action_id, binding, source, shared_switch),
        else: persist_switch(scope, action_id, binding, data_source_id, %{}, &no_audit/1)
    end
  end

  # DECISIONS #90 / ux U53: a platform-wide binding moves every mission that reads it. The
  # server recounts the blast radius, requires the reason, records both in the binding's event
  # and the platform audit, and refuses when the radius changed under the confirmation.
  defp switch_shared_binding(scope, action_id, binding, source, shared_switch) do
    guard = switch_guard()

    with {:ok, checked} <- guard.check_switch(binding, shared_switch) do
      from = guard.source_ref(binding.data_source_id)
      to = guard.source_ref(source)
      extra = guard.payload(from, to, checked.reason, checked.radius)

      # The platform audit entry commits with the switch, or the switch doesn't happen (#1297).
      audit = fn persisted -> guard.audit(persisted, from, to, checked, actor_id(scope)) end

      with {:ok, persisted} <-
             persist_switch(scope, action_id, binding, source.data_source_id, extra, audit) do
        {:ok,
         %{
           binding: persisted,
           recorded: %{
             affected_missions: checked.radius.affected_missions,
             live_passes_total: checked.radius.live_passes.total
           }
         }}
      end
    end
  end

  # The write re-checks the binding still points where this switch was read (expected_data_source_id,
  # under a row lock), so a switch made between the read and the write is refused, not overwritten.
  # A mission's own binding has no platform audit entry to commit with it.
  defp no_audit(_binding), do: :ok

  defp persist_switch(scope, action_id, %DataBinding{} = binding, data_source_id, extra, audit) do
    DataSources.persist_data_binding(
      %DataBinding{binding | data_source_id: data_source_id},
      before_commit: audit,
      expected_data_source_id: binding.data_source_id,
      actor_id: actor_id(scope),
      payload:
        action_id
        |> action_payload()
        |> Map.merge(%{
          "previous_data_source_id" => binding.data_source_id,
          "current_data_source_id" => data_source_id
        })
        |> Map.merge(extra)
    )
  end

  defp source_action(scope, mission_id, action_id, data_source_id) do
    with {:ok, source} <- scoped_source(scope.organization_id, mission_id, data_source_id),
         :ok <- writable(scope, source) do
      execute_source_action(scope, mission_id, action_id, source)
    end
  end

  defp execute_source_action(
         scope,
         _mission_id,
         "disable-source" = action_id,
         source
       ) do
    DataSources.disable_data_source(source.data_source_id, %{}, write_opts(scope, action_id))
  end

  defp execute_source_action(
         scope,
         _mission_id,
         "enable-source" = action_id,
         source
       ) do
    DataSources.enable_data_source(source.data_source_id, %{}, write_opts(scope, action_id))
  end

  defp execute_source_action(
         scope,
         _mission_id,
         "reconcile-tsdb-backend" = action_id,
         source
       ) do
    ManagedResourceOperations.reconcile_tsdb_backend(
      source.data_source_id,
      %{},
      write_opts(scope, action_id)
    )
  end

  defp execute_source_action(
         scope,
         _mission_id,
         "deprovision-tsdb-backend" = action_id,
         source
       ) do
    case ManagedResourceOperations.request_tsdb_backend(
           source.data_source_id,
           :deprovision,
           %{},
           write_opts(scope, action_id)
         ) do
      {:ok, persisted_source, job} -> {:ok, %{source: persisted_source, job: job}}
      other -> other
    end
  end

  defp execute_source_action(
         scope,
         _mission_id,
         "provision-tsdb-backend" = action_id,
         source
       ) do
    case ManagedResourceOperations.request_tsdb_backend(
           source.data_source_id,
           :provision,
           %{},
           write_opts(scope, action_id)
         ) do
      {:ok, persisted_source, job} -> {:ok, %{source: persisted_source, job: job}}
      other -> other
    end
  end

  defp execute_source_action(
         scope,
         mission_id,
         "probe-source" = action_id,
         source
       ) do
    case DataSourceControl.probe(
           source.data_source_id,
           %{mission_id: mission_id},
           [
             actor_id: actor_id(scope),
             materialize_adapter_capabilities?: true,
             payload: action_payload(action_id)
           ] ++ source_probe_opts(source)
         ) do
      {:ok, event, status} -> {:ok, %{event: event, status: status}}
      other -> other
    end
  end

  defp rotate_source_credential(
         scope,
         mission_id,
         action_id,
         data_source_id,
         credentials_ref
       ) do
    with {:ok, source} <- scoped_source(scope.organization_id, mission_id, data_source_id),
         :ok <- writable(scope, source) do
      if source.credentials_ref == credentials_ref,
        do: rotate_current_reference(scope, mission_id, action_id, source),
        else: rotate_to_new_reference(scope, mission_id, action_id, source, credentials_ref)
    end
  end

  # The same reference: its material was rotated behind it, so it gets a new version.
  defp rotate_current_reference(scope, mission_id, action_id, source) do
    with {:ok, reference, event} <-
           DataSourceCredentials.rotate_reference(
             scope.organization_id,
             source.credentials_ref,
             %{
               data_source_id: source.data_source_id,
               organization_id: scope.organization_id,
               mission_id: mission_id,
               payload: action_payload(action_id)
             },
             actor_id: actor_id(scope)
           ) do
      {:ok, %{reference: reference, event: event}}
    end
  end

  # A new reference (L11 W5, 'rotates to that reference'; qa (B)): registered like a source's
  # first one, from the current reference's provider and material metadata, then the source
  # points at it. The old reference stays as it was.
  defp rotate_to_new_reference(scope, mission_id, action_id, source, credentials_ref) do
    attrs = rotation_attrs(source, credentials_ref)
    payload = action_payload(action_id)

    with :ok <-
           maybe_register_credentials(attrs, scope.organization_id, mission_id, payload, scope),
         {:ok, reference} <-
           DataSourceCredentials.fetch_reference(scope.organization_id, credentials_ref),
         :ok <- reference_scope(reference, scope.organization_id, mission_id, source),
         {:ok, persisted} <-
           DataSources.persist_data_source(%DataSource{source | credentials_ref: credentials_ref},
             actor_id: actor_id(scope),
             payload: payload
           ) do
      {:ok, %{source: persisted, reference: reference}}
    end
  end

  defp rotation_attrs(%DataSource{} = source, credentials_ref) do
    current =
      case source.credentials_ref && source.organization_id &&
             DataSourceCredentials.fetch_reference(source.organization_id, source.credentials_ref) do
        {:ok, reference} -> reference
        _none -> nil
      end

    metadata = (current && current.metadata) || %{}
    source_metadata = source.metadata || %{}

    %{
      credentials_ref: credentials_ref,
      data_source_id: source.data_source_id,
      owner: source.owner,
      kind: source.kind,
      credential_provider: current && current.provider,
      storage: metadata_text(source_metadata, :storage),
      endpoint_ref: metadata_text(metadata, :endpoint_ref),
      material_env_profile: metadata_text(metadata, :material_env_profile),
      http_endpoint_env: metadata_text(metadata, :http_endpoint_env)
    }
  end

  defp metadata_text(metadata, key) when is_map(metadata) and is_atom(key),
    do: Map.get(metadata, key) || Map.get(metadata, Atom.to_string(key))

  # A reference that already exists must be this source's, in this mission and organization.
  defp reference_scope(reference, organization_id, mission_id, source) do
    if reference.data_source_id in [nil, source.data_source_id] and
         reference.organization_id in [nil, organization_id] and
         reference.mission_id in [nil, mission_id],
       do: :ok,
       else: {:error, :credential_reference_in_use}
  end

  defp deployment_action(scope, mission_id, action_id, job_id) do
    with {:ok, %Job{} = job} <- Jobs.fetch_job(job_id),
         :ok <- scoped_job?(scope.organization_id, mission_id, job),
         :ok <- writable_job_source(scope, mission_id, job) do
      case action_id do
        "retry-deployment-run" ->
          ManagedResourceOperations.retry_deployment_run(job_id)

        "requeue-deployment-run" ->
          ManagedResourceOperations.requeue_deployment_run(job_id)
      end
    end
  end

  defp scoped_source(organization_id, mission_id, data_source_id) do
    case Enum.find(
           DataSources.list_data_sources(organization_id, mission_id),
           &(&1.data_source_id == data_source_id)
         ) do
      %DataSource{} = source -> {:ok, source}
      nil -> {:error, :scope_mismatch}
    end
  end

  # Reads are scoped to the organization, mission and the platform-shared records
  # (list_data_sources/2 and list_data_bindings/2 include organization_id nil). Writes must
  # target the caller's own: a platform-shared source or binding, used by every tenant, only by
  # a platform admin in admin mode.
  # todo(authz): Cedar should decide who may change a data source or binding (any mission
  # operator for their organization's own today; platform admins in admin mode for shared ones).
  defp writable(%Scope{organization_id: organization_id}, %{organization_id: organization_id})
       when is_binary(organization_id),
       do: :ok

  defp writable(%Scope{} = scope, %{organization_id: nil}) do
    if Scope.admin_mode?(scope), do: :ok, else: {:error, :platform_source}
  end

  defp writable(_scope, _record), do: {:error, :scope_mismatch}

  defp writable_job_source(scope, mission_id, %Job{} = job) do
    case payload_value(job.payload, :data_source_id) do
      id when is_binary(id) ->
        with {:ok, source} <- scoped_source(scope.organization_id, mission_id, id),
             do: writable(scope, source)

      _no_source ->
        :ok
    end
  end

  defp scoped_binding(organization_id, mission_id, binding_id) do
    case Enum.find(
           DataSources.list_data_bindings(organization_id, mission_id),
           &(&1.binding_id == binding_id)
         ) do
      %DataBinding{} = binding -> {:ok, binding}
      nil -> {:error, :scope_mismatch}
    end
  end

  # The switch was confirmed against the binding's source at the time; another switch since then
  # refuses it (the console sends what its sheet showed).
  defp expected_source?(%DataBinding{data_source_id: expected}, expected), do: :ok

  defp expected_source?(%DataBinding{data_source_id: current}, _stale),
    do: {:error, {:binding_changed, current}}

  defp different_source?(%DataBinding{data_source_id: data_source_id}, data_source_id),
    do: {:error, :same_data_source}

  defp different_source?(%DataBinding{}, _data_source_id), do: :ok

  # A platform-wide binding serves every tenant that falls back to it, so it may only point at a
  # platform-shared source: switching it to one organization's own source would send every other
  # tenant's data there (api-ops' sweep, 11-15). Platform-shared means no organization, no mission
  # AND :shared isolation (domain: a :shared source may still carry an organization). A mission's
  # own binding may use either.
  defp shared_target?(%DataSource{} = source, %DataBinding{} = binding) do
    cond do
      not switch_guard().shared?(binding) -> :ok
      platform_source?(source) -> :ok
      true -> {:error, :platform_target_required}
    end
  end

  defp platform_source?(%DataSource{
         organization_id: nil,
         mission_id: nil,
         isolation_level: :shared
       }),
       do: true

  defp platform_source?(%DataSource{}), do: false

  defp compatible_source?(%DataSource{} = source, %DataBinding{} = binding) do
    if DataSource.active?(source) and
         AdapterRegistry.logical_source(source.adapter, ExtensionPorts.adapter_policy()) ==
           binding.logical_source do
      :ok
    else
      {:error, :incompatible_data_source}
    end
  end

  defp scoped_job?(organization_id, mission_id, %Job{} = job) do
    payload_organization_id = payload_value(job.payload, :organization_id)
    payload_mission_id = payload_value(job.payload, :mission_id)

    if job.mission_id == mission_id and payload_organization_id in [nil, organization_id] and
         payload_mission_id in [nil, mission_id] do
      :ok
    else
      {:error, :scope_mismatch}
    end
  end

  defp data_source(attrs, organization_id, mission_id) do
    %DataSource{
      data_source_id: attrs.data_source_id,
      owner: attrs.owner,
      kind: attrs.kind,
      adapter: attrs.adapter_definition.module,
      organization_id: organization_id,
      mission_id: mission_id,
      isolation_level: attrs.isolation_level,
      credentials_ref: attrs.credentials_ref,
      capabilities: attrs.adapter_definition.default_data_source_capabilities,
      metadata:
        compact(%{
          storage: attrs.storage,
          registered_by: @write_source,
          logical_source: attrs.logical_source,
          endpoint_ref: attrs.endpoint_ref,
          material_env_profile: attrs.material_env_profile,
          display_name: attrs.display_name
        })
    }
  end

  defp source_probe_opts(%DataSource{} = source) do
    if metadata_value(source.metadata, :storage) in [:questdb, "questdb"] and
         Enum.any?([:http_endpoint, :material_env_profile, :http_endpoint_env], fn key ->
           metadata_value(source.metadata, key) not in [nil, ""]
         end) do
      [questdb_probe?: true]
    else
      []
    end
  end

  defp write_opts(scope, action_id) do
    [actor_id: actor_id(scope), payload: action_payload(action_id)]
  end

  defp action_payload(action_id),
    do: %{"source" => @write_source, "action_id" => action_id}

  defp actor_id(%Scope{user: %{user_id: user_id}}) when is_binary(user_id), do: user_id

  defp actor_id(%Scope{service_identity: %{service_identity_id: service_identity_id}})
       when is_binary(service_identity_id),
       do: service_identity_id

  defp actor_id(_scope), do: nil

  defp metadata_value(metadata, key) when is_map(metadata) and is_atom(key),
    do: Map.get(metadata, key, Map.get(metadata, Atom.to_string(key)))

  defp metadata_value(_metadata, _key), do: nil

  defp payload_value(payload, key) when is_map(payload) and is_atom(key),
    do: Map.get(payload, key, Map.get(payload, Atom.to_string(key)))

  defp payload_value(_payload, _key), do: nil

  defp source_owner(:byo_tsdb), do: :customer
  defp source_owner(:managed_tsdb), do: :cadence

  defp credential_kind(:byo_tsdb), do: :byo_tsdb_connection
  defp credential_kind(:managed_tsdb), do: :managed_tsdb_connection

  defp compact(params) do
    params
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp blank_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
