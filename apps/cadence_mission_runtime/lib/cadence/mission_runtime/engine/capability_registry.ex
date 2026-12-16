defmodule Cadence.MissionRuntime.Engine.CapabilityRegistry do
  @moduledoc """
  Supervised runtime service boundary around the registered first-party
  capability families.
  """

  use GenServer

  alias Cadence.Boundary.Modules
  alias Cadence.Capability.Descriptor
  alias Cadence.MissionRuntime.Capabilities.{ExecutionContext, ExecutionResult}
  alias Cadence.MissionRuntime.Capabilities.Registry, as: StaticRegistry
  alias Cadence.MissionRuntime.Engine.ActivationContext

  @type state :: %{
          families: StaticRegistry.t(),
          descriptors: %{required(atom()) => Descriptor.t()}
        }

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @spec fetch_family(atom()) :: {:ok, module()} | {:error, term()}
  def fetch_family(family_key) when is_atom(family_key), do: fetch_family(__MODULE__, family_key)

  @spec fetch_family(GenServer.server(), atom()) :: {:ok, module()} | {:error, term()}
  def fetch_family(server, family_key) when is_atom(family_key),
    do: GenServer.call(server, {:fetch_family, family_key})

  @spec fetch_descriptor(atom()) :: {:ok, Descriptor.t()} | {:error, term()}
  def fetch_descriptor(family_key) when is_atom(family_key),
    do: fetch_descriptor(__MODULE__, family_key)

  @spec fetch_descriptor(GenServer.server(), atom()) :: {:ok, Descriptor.t()} | {:error, term()}
  def fetch_descriptor(server, family_key) when is_atom(family_key),
    do: GenServer.call(server, {:fetch_descriptor, family_key})

  @spec build_instance(atom(), term(), ActivationContext.t()) :: {:ok, term()} | {:error, term()}
  def build_instance(family_key, configuration, %ActivationContext{} = activation_context)
      when is_atom(family_key) do
    build_instance(__MODULE__, family_key, configuration, activation_context)
  end

  @spec build_instance(GenServer.server(), atom(), term(), ActivationContext.t()) ::
          {:ok, term()} | {:error, term()}
  def build_instance(server, family_key, configuration, %ActivationContext{} = activation_context)
      when is_atom(family_key),
      do: GenServer.call(server, {:build_instance, family_key, configuration, activation_context})

  @spec init_managed_application(atom(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def init_managed_application(family_key, configuration, %ExecutionContext{} = execution_context)
      when is_atom(family_key) do
    init_managed_application(__MODULE__, family_key, configuration, execution_context)
  end

  @spec init_managed_application(
          GenServer.server(),
          atom(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def init_managed_application(
        server,
        family_key,
        configuration,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:init_managed_application, family_key, configuration, execution_context}
    )
  end

  @spec handle_managed_record(atom(), term(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_managed_record(
        family_key,
        record,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    handle_managed_record(__MODULE__, family_key, record, application_state, execution_context)
  end

  @spec handle_managed_record(
          GenServer.server(),
          atom(),
          term(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_managed_record(
        server,
        family_key,
        record,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:handle_managed_record, family_key, record, application_state, execution_context}
    )
  end

  @spec handle_managed_timer(atom(), binary(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_managed_timer(
        family_key,
        timer_key,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) and is_binary(timer_key) do
    handle_managed_timer(
      __MODULE__,
      family_key,
      timer_key,
      application_state,
      execution_context
    )
  end

  @spec handle_managed_timer(
          GenServer.server(),
          atom(),
          binary(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_managed_timer(
        server,
        family_key,
        timer_key,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) and is_binary(timer_key) do
    GenServer.call(
      server,
      {:handle_managed_timer, family_key, timer_key, application_state, execution_context}
    )
  end

  @spec snapshot_managed_state(atom(), term(), ExecutionContext.t()) ::
          {:ok, term()} | {:error, term()}
  def snapshot_managed_state(
        family_key,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    snapshot_managed_state(__MODULE__, family_key, application_state, execution_context)
  end

  @spec snapshot_managed_state(
          GenServer.server(),
          atom(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, term()} | {:error, term()}
  def snapshot_managed_state(
        server,
        family_key,
        application_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:snapshot_managed_state, family_key, application_state, execution_context}
    )
  end

  @spec init_transport_extension(atom(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def init_transport_extension(family_key, configuration, %ExecutionContext{} = execution_context)
      when is_atom(family_key) do
    init_transport_extension(__MODULE__, family_key, configuration, execution_context)
  end

  @spec init_transport_extension(
          GenServer.server(),
          atom(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def init_transport_extension(
        server,
        family_key,
        configuration,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:init_transport_extension, family_key, configuration, execution_context}
    )
  end

  @spec handle_transport_event(atom(), term(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_event(
        family_key,
        event,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    handle_transport_event(__MODULE__, family_key, event, transport_state, execution_context)
  end

  @spec handle_transport_event(
          GenServer.server(),
          atom(),
          term(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_event(
        server,
        family_key,
        event,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:handle_transport_event, family_key, event, transport_state, execution_context}
    )
  end

  @spec handle_transport_control_input(atom(), term(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_control_input(
        family_key,
        control_input,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    handle_transport_control_input(
      __MODULE__,
      family_key,
      control_input,
      transport_state,
      execution_context
    )
  end

  @spec handle_transport_control_input(
          GenServer.server(),
          atom(),
          term(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_control_input(
        server,
        family_key,
        control_input,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:handle_transport_control_input, family_key, control_input, transport_state,
       execution_context}
    )
  end

  @doc """
  Whether the transport extension can take an uplink release now (#33): its optional
  `uplink_readiness/1`, else `:ok`.
  """
  @spec transport_uplink_readiness(GenServer.server(), atom(), term()) :: :ok | {:error, term()}
  def transport_uplink_readiness(server \\ __MODULE__, family_key, transport_state)
      when is_atom(family_key) do
    GenServer.call(server, {:transport_uplink_readiness, family_key, transport_state})
  end

  @spec handle_transport_timer(atom(), binary(), term(), ExecutionContext.t()) ::
          {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_timer(
        family_key,
        timer_key,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) and is_binary(timer_key) do
    handle_transport_timer(__MODULE__, family_key, timer_key, transport_state, execution_context)
  end

  @spec handle_transport_timer(
          GenServer.server(),
          atom(),
          binary(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, ExecutionResult.t()} | {:error, term()}
  def handle_transport_timer(
        server,
        family_key,
        timer_key,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) and is_binary(timer_key) do
    GenServer.call(
      server,
      {:handle_transport_timer, family_key, timer_key, transport_state, execution_context}
    )
  end

  def export_protocol_checkpoint(server, family, transport_state, context),
    do:
      GenServer.call(
        server,
        {:protocol_checkpoint, :export_checkpoint, family, [transport_state, context]}
      )

  def restore_protocol_checkpoint(server, family, document, fresh_state, context),
    do:
      GenServer.call(
        server,
        {:protocol_checkpoint, :restore_checkpoint, family, [document, fresh_state, context]}
      )

  @spec snapshot_transport_state(atom(), term(), ExecutionContext.t()) ::
          {:ok, term()} | {:error, term()}
  def snapshot_transport_state(
        family_key,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    snapshot_transport_state(__MODULE__, family_key, transport_state, execution_context)
  end

  @spec snapshot_transport_state(
          GenServer.server(),
          atom(),
          term(),
          ExecutionContext.t()
        ) :: {:ok, term()} | {:error, term()}
  def snapshot_transport_state(
        server,
        family_key,
        transport_state,
        %ExecutionContext{} = execution_context
      )
      when is_atom(family_key) do
    GenServer.call(
      server,
      {:snapshot_transport_state, family_key, transport_state, execution_context}
    )
  end

  @impl true
  def init(_opts) do
    families = StaticRegistry.default()

    descriptors =
      Enum.reduce_while(families, {:ok, %{}}, fn {family_key, _family_module}, {:ok, acc} ->
        case StaticRegistry.fetch_descriptor(families, family_key) do
          {:ok, %Descriptor{} = descriptor} ->
            {:cont, {:ok, Map.put(acc, family_key, descriptor)}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end)

    case descriptors do
      {:ok, descriptor_map} ->
        {:ok, %{families: families, descriptors: descriptor_map}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call({:fetch_family, family_key}, _from, %{families: families} = state) do
    reply =
      case Map.fetch(families, family_key) do
        {:ok, family_module} -> {:ok, family_module}
        :error -> {:error, {:unknown_capability_family, family_key}}
      end

    {:reply, reply, state}
  end

  def handle_call({:fetch_descriptor, family_key}, _from, %{descriptors: descriptors} = state) do
    reply =
      case Map.fetch(descriptors, family_key) do
        {:ok, descriptor} -> {:ok, descriptor}
        :error -> {:error, {:unknown_capability_family, family_key}}
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:build_instance, family_key, configuration, %ActivationContext{} = activation_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key) do
        family_module.build_instance(configuration, activation_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:init_managed_application, family_key, configuration,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_managed_application_family(family_module) do
        family_module.init_instance(configuration, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:handle_managed_record, family_key, record, application_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_managed_application_family(family_module) do
        family_module.handle_record(record, application_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:handle_managed_timer, family_key, timer_key, application_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_managed_application_family(family_module) do
        family_module.handle_timer(timer_key, application_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:snapshot_managed_state, family_key, application_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_managed_application_family(family_module) do
        family_module.snapshot_state(application_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:init_transport_extension, family_key, configuration,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        family_module.init_transport(configuration, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:handle_transport_event, family_key, event, transport_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        family_module.handle_transport_event(event, transport_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:handle_transport_control_input, family_key, control_input, transport_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        family_module.handle_control_input(control_input, transport_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call({:transport_uplink_readiness, family_key, transport_state}, _from, state) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        if Modules.exports?(family_module, :uplink_readiness, 1),
          do: family_module.uplink_readiness(transport_state),
          else: :ok
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:handle_transport_timer, family_key, timer_key, transport_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        family_module.handle_timer(timer_key, transport_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call(
        {:snapshot_transport_state, family_key, transport_state,
         %ExecutionContext{} = execution_context},
        _from,
        state
      ) do
    reply =
      with {:ok, family_module} <- fetch_family_reply(state, family_key),
           :ok <- validate_transport_extension_family(family_module) do
        family_module.snapshot_state(transport_state, execution_context)
      end

    {:reply, reply, state}
  end

  def handle_call({:protocol_checkpoint, operation, family, args}, _from, state)
      when operation in [:export_checkpoint, :restore_checkpoint] do
    result =
      with {:ok, module} <- fetch_family_reply(state, family),
           :ok <- validate_transport_extension_family(module),
           true <- Modules.exports?(module, operation, length(args)) do
        apply(module, operation, args)
      else
        false -> {:error, :unsupported_protocol_restoration}
        error -> error
      end

    {:reply, result, state}
  end

  defp fetch_family_reply(%{families: families}, family_key) do
    case Map.fetch(families, family_key) do
      {:ok, family_module} -> {:ok, family_module}
      :error -> {:error, {:unknown_capability_family, family_key}}
    end
  end

  defp validate_managed_application_family(family_module) do
    if Modules.exports?(family_module, :init_instance, 2) and
         Modules.exports?(family_module, :handle_record, 3) and
         Modules.exports?(family_module, :handle_timer, 3) and
         Modules.exports?(family_module, :snapshot_state, 2) do
      :ok
    else
      {:error, {:not_a_managed_application_family, family_module}}
    end
  end

  defp validate_transport_extension_family(family_module) do
    if Modules.exports?(family_module, :init_transport, 2) and
         Modules.exports?(family_module, :handle_transport_event, 3) and
         Modules.exports?(family_module, :handle_control_input, 3) and
         Modules.exports?(family_module, :handle_timer, 3) and
         Modules.exports?(family_module, :snapshot_state, 2) do
      :ok
    else
      {:error, {:not_a_transport_extension_family, family_module}}
    end
  end
end
