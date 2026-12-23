defmodule Cadence.Telemetry.Storage.HistoryStore do
  @moduledoc """
  Pluggable backend for telemetry sample history.
  """

  alias Cadence.Boundary.Modules
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Storage.Contracts.PhysicalSampleQuery
  alias Cadence.Telemetry.Storage.Storage

  @default_backend Cadence.Telemetry.Storage.HistoryStore.Noop

  # What a window may hold before it is answered by the store's aggregate instead of its samples
  # (QA-2310). A raw read returns at most one row more (`read_limit/0`), so a caller that asks for
  # `max_samples() + 1` learns the window is larger than the cap instead of being handed a clamped
  # list that looks complete.
  @max_samples 10_000

  @doc "The most samples a window may hold to be answered raw; larger windows are bucketed or marked truncated."
  @spec max_samples() :: pos_integer()
  def max_samples, do: @max_samples

  @doc "The most rows one raw history read returns: the cap and the one row that says the window is larger."
  @spec read_limit() :: pos_integer()
  def read_limit, do: @max_samples + 1

  @type policy :: %{
          required(:backend) => module(),
          required(:backend_opts) => keyword(),
          optional(:storage_policy) => Storage.policy() | nil
        }

  @callback child_spec(keyword()) :: Supervisor.child_spec() | nil
  @callback persist_samples([Sample.t()]) :: :ok | {:error, term()}
  @callback persist_samples([Sample.t()], keyword()) :: :ok | {:error, term()}
  @callback sample_history(binary(), binary(), keyword()) :: [Sample.t()]
  @callback sample_history(binary(), binary(), keyword(), keyword()) :: [Sample.t()]
  @callback sample_history_result(binary(), binary(), keyword()) ::
              {:ok, %{samples: [Sample.t()], diagnostics: map()}} | {:error, term()}
  @callback sample_history_result(binary(), binary(), keyword(), keyword()) ::
              {:ok, %{samples: [Sample.t()], diagnostics: map()}} | {:error, term()}
  @callback sample_watermark_result(binary(), binary(), keyword()) ::
              {:ok, map()} | {:error, term()}
  @callback sample_watermark_result(binary(), binary(), keyword(), keyword()) ::
              {:ok, map()} | {:error, term()}
  @callback decimated_sample_history_result(binary(), binary(), keyword()) ::
              {:ok, %{buckets: [map()], diagnostics: map()}} | {:error, term()}
  @callback decimated_sample_history_result(binary(), binary(), keyword(), keyword()) ::
              {:ok, %{buckets: [map()], diagnostics: map()}} | {:error, term()}
  @callback observation_page(binary(), binary(), keyword()) ::
              {:ok, [Sample.t()]} | {:error, term()}
  @callback reset() :: :ok
  @callback reset(keyword()) :: :ok
  @callback fetch_sample(PhysicalSampleQuery.t(), keyword()) ::
              {:ok, %{organization_id: binary(), sample: Sample.t()}} | {:error, term()}

  @optional_callbacks decimated_sample_history_result: 3,
                      decimated_sample_history_result: 4,
                      persist_samples: 2,
                      sample_history_result: 3,
                      sample_history_result: 4,
                      sample_history: 4,
                      sample_watermark_result: 3,
                      sample_watermark_result: 4,
                      reset: 1,
                      fetch_sample: 2,
                      observation_page: 3

  @doc """
  Fetches an exact physical record through a captured history backend.

  There is deliberately no fallback to history, current values, or Postgres
  when a backend does not implement physical lookup. The callback returns the
  stored tenant identity separately because legacy Sample structs lack it.
  """
  @spec fetch_sample(PhysicalSampleQuery.t(), keyword()) :: {:ok, Sample.t()} | {:error, term()}
  def fetch_sample(%PhysicalSampleQuery{} = query, opts \\ []) when is_list(opts),
    do: fetch_sample(configured_policy(), query, opts)

  @spec fetch_sample(policy(), PhysicalSampleQuery.t(), keyword()) ::
          {:ok, Sample.t()} | {:error, term()}
  def fetch_sample(%{} = policy, %PhysicalSampleQuery{} = query, opts) when is_list(opts) do
    with :ok <- PhysicalSampleQuery.validate(query) do
      backend = backend(policy)

      if Modules.exports?(backend, :fetch_sample, 2) do
        backend.fetch_sample(query, operation_opts(policy, opts))
        |> validate_physical_sample_result(query)
      else
        {:error, {:unsupported_history_capability, backend, :fetch_sample}}
      end
    end
  end

  defp validate_physical_sample_result(
         {:ok, %{organization_id: organization_id, sample: %Sample{} = sample}},
         query
       ) do
    if PhysicalSampleQuery.matches?(query, sample, organization_id),
      do: {:ok, sample},
      else: {:error, :physical_sample_context_mismatch}
  end

  defp validate_physical_sample_result({:error, _reason} = error, _query), do: error

  defp validate_physical_sample_result(_result, _query),
    do: {:error, :invalid_physical_sample_result}

  @doc """
  Builds a child spec from the current application configuration.

  This compatibility arity reads application configuration when called. The
  supervised runtime uses `child_spec/1` with a policy captured at startup.
  """
  @spec child_spec() :: Supervisor.child_spec() | nil
  def child_spec, do: child_spec(configured_policy())

  @spec child_spec(policy()) :: Supervisor.child_spec() | nil
  def child_spec(%{backend: backend, backend_opts: backend_opts}) do
    backend = ensure_backend_loaded!(backend)

    if Modules.exports?(backend, :child_spec, 1) do
      backend.child_spec(backend_opts)
    end
  end

  @doc """
  Persists samples using the current application configuration.

  Prefer `persist_samples/2` when a caller owns a captured backend policy.
  """
  @spec persist_samples([Sample.t()]) :: :ok | {:error, term()}
  def persist_samples(samples) when is_list(samples),
    do: persist_samples(configured_policy(), samples)

  @spec persist_samples(policy(), [Sample.t()]) :: :ok | {:error, term()}
  def persist_samples(%{} = policy, samples) when is_list(samples) do
    backend = backend(policy)

    if Modules.exports?(backend, :persist_samples, 2) do
      backend.persist_samples(samples, backend_context(policy))
    else
      backend.persist_samples(samples)
    end
  end

  @spec sample_history(binary(), binary(), keyword()) :: [Sample.t()]
  def sample_history(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_history(configured_policy(), mission_id, point_id, opts)
  end

  @spec sample_history(policy(), binary(), binary(), keyword()) :: [Sample.t()]
  def sample_history(%{} = policy, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_history_from_backend(policy, backend(policy), mission_id, point_id, opts)
  end

  @spec sample_history(binary(), binary(), binary(), keyword()) :: [Sample.t()]
  def sample_history(organization_id, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_history(mission_id, point_id, Keyword.put_new(opts, :organization_id, organization_id))
  end

  @doc """
  One keyset page of a point's raw observations, newest first on `:time_axis`, every recorded
  validity state, with each row's revision where the backend stores it (#695). Options:
  `:spacecraft_id`, `:from`, `:to`, `:validity_states`, `:after` (`{time, sample_id}`), `:limit`.
  Not every backend can: `{:error, {:unsupported_history_capability, backend, :observation_page}}`.
  """
  @spec observation_page(binary(), binary(), binary(), keyword()) ::
          {:ok, [Sample.t()]} | {:error, term()}
  def observation_page(organization_id, mission_id, point_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(point_id) and
             is_list(opts) do
    policy = configured_policy()
    backend = backend(policy)
    opts = Keyword.put(opts, :organization_id, organization_id)

    if Modules.exports?(backend, :observation_page, 3),
      do: backend.observation_page(mission_id, point_id, operation_opts(policy, opts)),
      else: {:error, {:unsupported_history_capability, backend, :observation_page}}
  end

  @spec sample_history_result(binary(), binary(), keyword()) ::
          {:ok, %{samples: [Sample.t()], diagnostics: map()}} | {:error, term()}
  def sample_history_result(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_history_result(configured_policy(), mission_id, point_id, opts)
  end

  @spec sample_history_result(policy(), binary(), binary(), keyword()) ::
          {:ok, %{samples: [Sample.t()], diagnostics: map()}} | {:error, term()}
  def sample_history_result(%{} = policy, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    backend = backend(policy)

    cond do
      Modules.exports?(backend, :sample_history_result, 4) ->
        backend.sample_history_result(mission_id, point_id, opts, policy.backend_opts)

      Modules.exports?(backend, :sample_history_result, 3) ->
        backend.sample_history_result(mission_id, point_id, operation_opts(policy, opts))

      true ->
        {:ok,
         %{
           samples: sample_history_from_backend(policy, backend, mission_id, point_id, opts),
           diagnostics: %{}
         }}
    end
  end

  @spec sample_history_result(binary(), binary(), binary(), keyword()) ::
          {:ok, %{samples: [Sample.t()], diagnostics: map()}} | {:error, term()}
  def sample_history_result(organization_id, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_history_result(
      mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, organization_id)
    )
  end

  @spec decimated_sample_history(binary(), binary(), keyword()) ::
          {:ok, [map()]} | {:error, term()}
  def decimated_sample_history(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    decimated_sample_history(configured_policy(), mission_id, point_id, opts)
  end

  @spec decimated_sample_history(policy(), binary(), binary(), keyword()) ::
          {:ok, [map()]} | {:error, term()}
  def decimated_sample_history(%{} = policy, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    case decimated_sample_history_result(policy, mission_id, point_id, opts) do
      {:ok, %{buckets: buckets}} -> {:ok, buckets}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec decimated_sample_history(binary(), binary(), binary(), keyword()) ::
          {:ok, [map()]} | {:error, term()}
  def decimated_sample_history(organization_id, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    decimated_sample_history(
      mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, organization_id)
    )
  end

  @spec decimated_sample_history_result(binary(), binary(), keyword()) ::
          {:ok, %{buckets: [map()], diagnostics: map()}} | {:error, term()}
  def decimated_sample_history_result(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    decimated_sample_history_result(configured_policy(), mission_id, point_id, opts)
  end

  @spec decimated_sample_history_result(policy(), binary(), binary(), keyword()) ::
          {:ok, %{buckets: [map()], diagnostics: map()}} | {:error, term()}
  def decimated_sample_history_result(%{} = policy, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    backend = backend(policy)

    result =
      cond do
        Modules.exports?(backend, :decimated_sample_history_result, 4) ->
          backend.decimated_sample_history_result(mission_id, point_id, opts, policy.backend_opts)

        Modules.exports?(backend, :decimated_sample_history_result, 3) ->
          backend.decimated_sample_history_result(
            mission_id,
            point_id,
            operation_opts(policy, opts)
          )

        true ->
          {:error, {:unsupported_history_capability, backend, :decimated_sample_history_result}}
      end

    case result do
      {:error, {:unsupported_history_capability, _, _}} = error -> error
      result -> normalize_decimated_history_result(result)
    end
  end

  @spec decimated_sample_history_result(binary(), binary(), binary(), keyword()) ::
          {:ok, %{buckets: [map()], diagnostics: map()}} | {:error, term()}
  def decimated_sample_history_result(organization_id, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    decimated_sample_history_result(
      mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, organization_id)
    )
  end

  @spec sample_watermark_result(binary(), binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def sample_watermark_result(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_watermark_result(configured_policy(), mission_id, point_id, opts)
  end

  @spec sample_watermark_result(policy(), binary(), binary(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def sample_watermark_result(%{} = policy, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    backend = backend(policy)

    cond do
      Modules.exports?(backend, :sample_watermark_result, 4) ->
        backend.sample_watermark_result(mission_id, point_id, opts, policy.backend_opts)

      Modules.exports?(backend, :sample_watermark_result, 3) ->
        backend.sample_watermark_result(mission_id, point_id, operation_opts(policy, opts))

      true ->
        {:error, {:unsupported_history_capability, backend, :sample_watermark_result}}
    end
  end

  @spec sample_watermark_result(binary(), binary(), binary(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def sample_watermark_result(organization_id, mission_id, point_id, opts)
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    sample_watermark_result(
      mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, organization_id)
    )
  end

  @spec reset() :: :ok
  def reset, do: reset(configured_policy())

  @spec reset(policy()) :: :ok
  def reset(%{backend_opts: backend_opts} = policy) do
    backend = backend(policy)

    cond do
      Modules.exports?(backend, :reset, 1) -> backend.reset(backend_opts)
      Modules.exports?(backend, :reset, 0) -> backend.reset()
      true -> :ok
    end
  end

  @doc false
  @spec policy(keyword() | map(), keyword()) :: policy()
  def policy(config, opts \\ [])
      when (is_list(config) or is_map(config)) and is_list(opts) do
    config = if is_map(config), do: Map.to_list(config), else: config

    %{
      backend: Keyword.get(config, :module, @default_backend),
      backend_opts: Keyword.delete(config, :module),
      storage_policy: Keyword.get(opts, :storage_policy)
    }
  end

  @doc """
  The newest value of every (spacecraft, point) a source endpoint has written in a mission: what a
  starting partition seeds the current-value store with (#831). `{:error,
  {:unsupported_history_capability, backend, :latest_for_source_endpoint}}` for a store that cannot.
  """
  @spec latest_for_source_endpoint(policy(), binary(), binary(), keyword()) ::
          {:ok, [Sample.t()]} | {:error, term()}
  def latest_for_source_endpoint(%{} = policy, mission_id, source_endpoint_id, opts \\ [])
      when is_binary(mission_id) and is_binary(source_endpoint_id) and is_list(opts) do
    backend = backend(policy)

    if Modules.exports?(backend, :latest_for_source_endpoint, 3) do
      backend.latest_for_source_endpoint(
        mission_id,
        source_endpoint_id,
        operation_opts(policy, opts)
      )
    else
      {:error, {:unsupported_history_capability, backend, :latest_for_source_endpoint}}
    end
  end

  @doc false
  @spec configured_policy() :: policy()
  def configured_policy do
    policy(
      Application.get_env(:cadence_telemetry, :telemetry_history_store, []),
      storage_policy: Storage.configured_policy()
    )
  end

  defp backend(%{backend: backend}), do: ensure_backend_loaded!(backend)

  defp operation_opts(%{backend_opts: backend_opts}, opts),
    do: Keyword.merge(backend_opts, opts)

  defp sample_history_from_backend(policy, backend, mission_id, point_id, opts) do
    if Modules.exports?(backend, :sample_history, 4) do
      backend.sample_history(mission_id, point_id, opts, policy.backend_opts)
    else
      backend.sample_history(mission_id, point_id, operation_opts(policy, opts))
    end
  end

  defp backend_context(%{backend_opts: backend_opts, storage_policy: storage_policy}) do
    Keyword.put(backend_opts, :storage_policy, storage_policy)
  end

  defp ensure_backend_loaded!(backend) when is_atom(backend) do
    case Code.ensure_loaded(backend) do
      {:module, ^backend} ->
        backend

      {:error, reason} ->
        raise "could not load telemetry history store backend #{inspect(backend)}: #{inspect(reason)}"
    end
  end

  defp normalize_decimated_history_result({:ok, %{buckets: buckets, diagnostics: diagnostics}})
       when is_list(buckets) and is_map(diagnostics) do
    {:ok, %{buckets: buckets, diagnostics: diagnostics}}
  end

  defp normalize_decimated_history_result({:ok, buckets}) when is_list(buckets) do
    {:ok, %{buckets: buckets, diagnostics: %{}}}
  end

  defp normalize_decimated_history_result({:error, reason}), do: {:error, reason}

  defp normalize_decimated_history_result(other) do
    {:error, {:invalid_decimated_history_result, other}}
  end
end
