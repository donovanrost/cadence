defmodule Cadence.Platform.Composition do
  @moduledoc """
  What `Cadence.Platform.Supervisor` needs to start: the supervisor's name, its children and the
  event bus with its child options.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. Nothing here
  names a higher layer, so the root composition builds this value first and passes the event bus
  on to the layers above.
  """

  alias Cadence.Platform.Observability

  @enforce_keys [:platform_supervisor_name, :platform_children, :event_bus, :event_bus_child_opts]
  defstruct @enforce_keys

  @type t :: %__MODULE__{}

  @doc "Builds the Platform composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, Cadence.Platform.EventBus)

    event_bus_child_opts =
      opts
      |> Keyword.get(:event_bus_child_opts, [])
      |> Keyword.put(:name, event_bus)
      |> Keyword.put_new(:delivery, :async)
      |> Keyword.put_new(:before_notify, nil)

    %__MODULE__{
      platform_supervisor_name:
        Keyword.get(opts, :platform_supervisor_name, Cadence.Platform.Supervisor),
      platform_children:
        Keyword.get(opts, :platform_children, [
          Cadence.Platform.Repo,
          {Phoenix.PubSub, name: Cadence.PubSub},
          Cadence.Platform.Accounts.AttemptLimit,
          Cadence.Platform.Auth.MissionOrganizationCache
        ]),
      event_bus: event_bus,
      event_bus_child_opts: event_bus_child_opts
    }
  end

  @doc """
  Captures the production Platform composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      event_bus_child_opts: Application.get_env(:cadence_platform, :event_bus, []),
      platform_children: configured_children()
    ]
    |> Keyword.merge(opts)
    |> new!()
  end

  defp configured_children do
    Enum.reject(
      [
        Observability.log_exporter_child_spec(),
        Observability.metrics_reporter_child_spec(),
        Observability.metrics_sampler_child_spec(),
        Cadence.Platform.Repo,
        {Phoenix.PubSub, name: Cadence.PubSub},
        Cadence.Platform.Accounts.AttemptLimit,
        Cadence.Platform.Auth.MissionOrganizationCache
      ],
      &is_nil/1
    )
  end
end
