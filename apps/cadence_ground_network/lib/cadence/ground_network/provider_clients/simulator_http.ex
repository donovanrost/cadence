defmodule Cadence.GroundNetwork.ProviderClients.SimulatorHTTP do
  @moduledoc "Req-backed client for Simulator Provider Contract v1."

  @behaviour Cadence.GroundNetwork.Providers.Client

  alias Cadence.GroundNetwork.ProviderClients.SimulatorHTTP.Request

  alias Cadence.Platform.RedactedJson

  alias Cadence.GroundNetwork.ProviderEvents.Event

  alias Cadence.GroundNetwork.Providers.Contracts.ProviderError

  alias Cadence.GroundNetwork.ProviderContact

  alias Cadence.GroundNetwork.Providers.{
    DeliveryProfile,
    Opportunity,
    ProviderCapabilities,
    ProviderContext,
    ServiceProfile
  }

  @impl true
  def validate_connection(%ProviderContext{} = context, opts \\ []) do
    Request.data(context, :get, "/provider/v1/account", opts)
  end

  @impl true
  def capabilities(%ProviderContext{} = context, opts \\ []) do
    with {:ok, data} <- Request.data(context, :get, "/provider/v1/capabilities", opts) do
      normalize(ProviderCapabilities.from_external(data))
    end
  end

  @impl true
  def list_spacecraft(%ProviderContext{} = context, params \\ %{}, opts \\ []) do
    list_inventory(context, "/provider/v1/spacecraft", params, opts)
  end

  @impl true
  def list_ground_stations(%ProviderContext{} = context, params \\ %{}, opts \\ []) do
    list_inventory(context, "/provider/v1/ground-stations", params, opts)
  end

  @impl true
  def list_service_profiles(%ProviderContext{} = context, params \\ %{}, opts \\ []) do
    with {:ok, data} <-
           Request.data(context, :get, "/provider/v1/service-profiles", put_params(opts, params)) do
      normalize_list(data, ServiceProfile)
    end
  end

  @impl true
  def list_delivery_profiles(%ProviderContext{} = context, params \\ %{}, opts \\ []) do
    with {:ok, data} <-
           Request.data(context, :get, "/provider/v1/delivery-profiles", put_params(opts, params)) do
      normalize_list(data, DeliveryProfile)
    end
  end

  @impl true
  def provision_delivery_profile(%ProviderContext{} = context, attrs, opts \\ []) do
    with {:ok, capabilities} <- effective_capabilities(context, opts),
         :ok <- require_operation(capabilities, :delivery_profile_provisioning),
         {:ok, data} <-
           Request.data(
             context,
             :post,
             "/provider/v1/delivery-profiles",
             Keyword.put(opts, :json, attrs)
           ) do
      normalize(DeliveryProfile.from_external(data))
    end
  end

  @impl true
  def upload_ephemeris(%ProviderContext{} = context, spacecraft_ref, ephemeris, opts \\ [])
      when is_binary(spacecraft_ref) and is_map(ephemeris) do
    path = "/provider/v1/spacecraft/#{URI.encode_www_form(spacecraft_ref)}/ephemeris"

    with {:ok, capabilities} <- effective_capabilities(context, opts) do
      if ProviderCapabilities.orbit_source(capabilities) == :accepts_ephemeris_upload,
        do: Request.data(context, :put, path, Keyword.put(opts, :json, ephemeris)),
        else: {:error, unsupported(:ephemeris_upload)}
    end
  end

  @impl true
  def search_opportunities(%ProviderContext{} = context, params, opts \\ []) do
    with {:ok, body} <-
           Request.envelope(
             context,
             :post,
             "/provider/v1/opportunities/search",
             Keyword.put(opts, :json, params)
           ),
         {:ok, opportunities} <- normalize_list(body["data"], Opportunity) do
      meta = Map.get(body, "meta", %{})

      {:ok,
       %{
         data: opportunities,
         next_cursor: meta["next_cursor"],
         truncated: Map.get(meta, "truncated", false),
         provider_evidence:
           meta
           |> Map.get("provider_evidence", %{})
           |> RedactedJson.sanitize()
       }}
    end
  end

  @impl true
  def reserve_contact(%ProviderContext{} = context, attrs, opts \\ []) do
    with {:ok, capabilities} <- effective_capabilities(context, opts),
         {:ok, request_opts} <- reservation_opts(capabilities, attrs, opts),
         {:ok, data} <-
           Request.data(
             context,
             :post,
             "/provider/v1/contacts",
             Keyword.put(request_opts, :json, attrs)
           ) do
      normalize(ProviderContact.from_external(data))
    end
  end

  @doc "The provider's result for a finished contact (S9); an error until it's available."
  @impl true
  def fetch_contact_result(%ProviderContext{} = context, provider_contact_ref, opts \\ []) do
    Request.data(context, :get, "/provider/v1/contacts/#{provider_contact_ref}/result", opts)
  end

  @doc "Asks the provider to attest the uplink session of a contact (#44 D2)."
  @impl true
  def attest_uplink_session(%ProviderContext{} = context, provider_contact_ref, attrs, opts \\ []) do
    Request.data(
      context,
      :post,
      "/provider/v1/contacts/#{provider_contact_ref}/uplink-attestation",
      Keyword.put(opts, :json, attrs)
    )
  end

  @impl true
  def describe_contact(%ProviderContext{} = context, provider_contact_ref, opts \\ []) do
    with {:ok, data} <-
           Request.data(context, :get, "/provider/v1/contacts/#{provider_contact_ref}", opts) do
      normalize(ProviderContact.from_external(data))
    end
  end

  @impl true
  def modify_contact(%ProviderContext{} = context, provider_contact_ref, attrs, opts \\ []) do
    with {:ok, capabilities} <- effective_capabilities(context, opts),
         :ok <- require_operation(capabilities, :contact_modification),
         {:ok, request_opts} <- reservation_opts(capabilities, attrs, opts),
         {:ok, data} <-
           Request.data(
             context,
             :patch,
             "/provider/v1/contacts/#{provider_contact_ref}",
             Keyword.put(request_opts, :json, attrs)
           ) do
      normalize(ProviderContact.from_external(data))
    end
  end

  @impl true
  def cancel_contact(%ProviderContext{} = context, provider_contact_ref, opts \\ []) do
    with {:ok, data} <-
           Request.data(
             context,
             :post,
             "/provider/v1/contacts/#{provider_contact_ref}/cancel",
             opts
           ) do
      normalize(ProviderContact.from_external(data))
    end
  end

  @impl true
  def find_contact_by_client_reference(%ProviderContext{} = context, client_reference, opts \\ []) do
    opts = put_params(opts, %{"client_reference" => client_reference})

    with {:ok, capabilities} <- effective_capabilities(context, opts),
         :ok <- require_recovery(capabilities),
         {:ok, contacts} <- Request.data(context, :get, "/provider/v1/contacts", opts),
         {:ok, contact} <- exactly_one_contact(contacts) do
      normalize(ProviderContact.from_external(contact))
    end
  end

  @impl true
  def events(%ProviderContext{} = context, cursor, opts \\ []) do
    params = if is_nil(cursor), do: %{}, else: %{"cursor" => cursor}

    with {:ok, capabilities} <- effective_capabilities(context, opts),
         :ok <- require_polling(capabilities),
         {:ok, body} <-
           Request.envelope(context, :get, "/provider/v1/events", put_params(opts, params)),
         {:ok, events} <- normalize_list(body["data"], Event) do
      meta = Map.get(body, "meta", %{})

      {:ok,
       %{
         data: events,
         next_cursor: meta["next_cursor"],
         truncated: Map.get(meta, "truncated", false)
       }}
    else
      {:error, %ProviderError{} = error} -> {:error, error}
      _other -> {:error, ProviderError.malformed(:event_page)}
    end
  end

  defp list_inventory(context, path, params, opts) do
    with {:ok, resources} <- Request.data(context, :get, path, put_params(opts, params)),
         true <- is_list(resources) and Enum.all?(resources, &is_map/1) do
      {:ok, Enum.map(resources, &sanitize_evidence/1)}
    else
      {:error, %ProviderError{} = error} -> {:error, error}
      _other -> {:error, ProviderError.malformed(:inventory)}
    end
  end

  defp effective_capabilities(
         %ProviderContext{capabilities: %ProviderCapabilities{} = caps},
         _opts
       ),
       do: {:ok, caps}

  defp effective_capabilities(context, opts), do: capabilities(context, opts)

  defp require_operation(%ProviderCapabilities{} = capabilities, operation) do
    if ProviderCapabilities.supports?(capabilities, operation) do
      :ok
    else
      {:error, unsupported(operation)}
    end
  end

  defp require_recovery(%ProviderCapabilities{reservation: %{recovery: :client_reference}}),
    do: :ok

  defp require_recovery(_capabilities), do: {:error, unsupported(:client_reference_recovery)}

  defp require_polling(%ProviderCapabilities{events: %{polling: true}}), do: :ok
  defp require_polling(_capabilities), do: {:error, unsupported(:event_polling)}

  defp unsupported(operation) do
    ProviderError.from_response(422, %{
      "error" => %{
        "code" => "unsupported_capability",
        "detail" => "provider does not support #{operation}"
      }
    })
  end

  defp reservation_opts(%ProviderCapabilities{} = capabilities, attrs, opts) do
    case capabilities.reservation.idempotency do
      :native -> native_idempotency_opts(opts)
      :client_reference -> require_client_reference(attrs, opts)
      :none -> {:ok, Keyword.delete(opts, :idempotency_key)}
    end
  end

  defp native_idempotency_opts(opts) do
    case Keyword.get(opts, :idempotency_key) do
      key when is_binary(key) and key != "" ->
        {:ok, add_header(opts, "idempotency-key", key)}

      _other ->
        {:error, ProviderError.invalid("native idempotency requires an idempotency key")}
    end
  end

  defp require_client_reference(attrs, opts) do
    if is_binary(attrs["client_reference"]) and attrs["client_reference"] != "",
      do: {:ok, Keyword.delete(opts, :idempotency_key)},
      else: {:error, ProviderError.invalid("client_reference is required")}
  end

  defp normalize({:ok, value}), do: {:ok, value}
  defp normalize({:error, reason}), do: {:error, ProviderError.malformed(reason)}

  defp normalize_list(data, module) when is_list(data) do
    Enum.reduce_while(data, {:ok, []}, fn item, {:ok, acc} ->
      case module.from_external(item) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, reason} -> {:halt, {:error, ProviderError.malformed(reason)}}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      error -> error
    end
  end

  defp normalize_list(_data, _module), do: {:error, ProviderError.malformed(:list)}

  defp exactly_one_contact([contact]) when is_map(contact), do: {:ok, contact}

  defp exactly_one_contact([]),
    do:
      {:error,
       ProviderError.from_response(404, %{
         "error" => %{"code" => "not_found", "detail" => "Contact not found"}
       })}

  defp exactly_one_contact(_contacts), do: {:error, ProviderError.malformed(:contact_list)}

  defp put_params(opts, params) when params == %{}, do: opts
  defp put_params(opts, params), do: Keyword.put(opts, :params, params)

  defp add_header(opts, name, value) do
    Keyword.update(opts, :headers, [{name, value}], &[{name, value} | &1])
  end

  defp sanitize_evidence(value), do: RedactedJson.sanitize(value)
end
