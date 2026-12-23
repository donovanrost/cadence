defmodule Cadence.GroundNetwork.Comms.TransportKind do
  @moduledoc """
  Allow-listed registry and behaviour for transport-kind specific configuration.

  Submitted form values are resolved through the explicit registry. They are
  never converted to atoms dynamically.
  """

  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.TransportKind.Definition
  alias Cadence.GroundNetwork.Comms.TransportKinds.TCPSocket
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.ProviderProfile

  @callback normalize_config(map()) :: {:ok, map()} | {:error, term()}
  @callback validate_config(map()) :: :ok | {:error, term()}
  @callback display_summary(map()) :: map()
  @callback definition() :: Definition.t()
  @callback from_delivery_profile(map()) :: {:ok, map()} | {:error, binary()}
  @callback materialize_provider_profile(Transport.t()) ::
              {:ok, ProviderProfile.t()} | {:error, term()}

  @type entry :: Definition.t()
  @type fetch_error ::
          :unsupported_transport_kind
          | :unsupported_transport_kind_version
          | :invalid_transport_kind_definition

  @spec all() :: [Definition.t()]
  def all, do: Enum.map(registry(), &elem(&1, 0))

  @spec available() :: [Definition.t()]
  def available, do: for({definition, :ok} <- registry(), do: definition)

  # The registered definitions with their verdicts. A definition is a constant of its module and
  # checking one walks every section and field, so each is built and checked once per loaded
  # version of the modules that hold it, not once per call (a transport run fetches its kind for
  # every op).
  defp registry do
    key = {__MODULE__, :registry, TCPSocket.module_info(:md5)}

    case :persistent_term.get(key, nil) do
      nil ->
        entries =
          for definition <- [TCPSocket.definition()],
              do: {definition, Definition.validate(definition)}

        :persistent_term.put(key, entries)
        entries

      entries ->
        entries
    end
  end

  @spec form_options() :: [{binary(), binary()}]
  def form_options do
    available()
    |> Enum.map(&{&1.label, &1.form_value})
    |> Enum.sort()
  end

  @spec resolve_form_value(binary(), pos_integer() | :latest | nil) ::
          {:ok, entry()} | {:error, fetch_error()}
  def resolve_form_value(value, version \\ :latest)

  def resolve_form_value(value, version) when is_binary(value) do
    case Enum.find(registry(), fn {definition, _verdict} -> definition.form_value == value end) do
      {%Definition{} = definition, verdict} when version in [:latest, nil, definition.version] ->
        verdict(definition, verdict)

      {%Definition{}, _verdict} ->
        {:error, :unsupported_transport_kind_version}

      nil ->
        {:error, :unsupported_transport_kind}
    end
  end

  def resolve_form_value(_value, _version), do: {:error, :unsupported_transport_kind}

  @spec fetch(Transport.transport_kind(), pos_integer() | :latest | nil) ::
          {:ok, entry()} | {:error, fetch_error()}
  def fetch(kind, version \\ :latest)

  def fetch(kind, version) when is_atom(kind) do
    case Enum.find(registry(), fn {definition, _verdict} -> definition.kind == kind end) do
      {%Definition{} = definition, verdict} when version in [:latest, nil, definition.version] ->
        verdict(definition, verdict)

      {%Definition{}, _verdict} ->
        {:error, :unsupported_transport_kind_version}

      nil ->
        {:error, :unsupported_transport_kind}
    end
  end

  def fetch(_kind, _version), do: {:error, :unsupported_transport_kind}

  defp verdict(definition, :ok), do: {:ok, definition}

  defp verdict(_definition, {:error, :invalid_transport_kind_definition}),
    do: {:error, :invalid_transport_kind_definition}
end
