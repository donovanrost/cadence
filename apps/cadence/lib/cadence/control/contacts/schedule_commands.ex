defmodule Cadence.Control.Contacts.ScheduleCommands do
  @moduledoc "Reviewed scheduling commands shared by durable operations and the console's scheduling endpoints."
  alias Cadence.Management.Comms.TransportStore
  alias Cadence.Management.ContactPlanning.Contracts.OpportunityCapability
  alias Cadence.Platform.Auth.Policy

  alias Cadence.Control.Contacts.{
    ProviderBooking,
    ProviderReservations,
    ProviderScheduling,
    ScheduleCancellations,
    SearchOutputBound,
    SingleBookings,
    UplinkLegs
  }

  alias Cadence.Platform.JSONBoundary
  alias Cadence.Platform.Missions

  @search_fields ~w(spacecraft_id route_key starts_at ends_at)
  @opportunity_max_age_seconds 900

  def execute(scope, mission, action, input) when action in ["search", "reserve", "cancel"] do
    # DECISIONS #78: the booker of a single booking may cancel it.
    permission =
      if action == "cancel",
        do:
          SingleBookings.cancel_permission(
            scope.organization_id,
            mission,
            SingleBookings.cancel_target(input),
            scope.user && scope.user.user_id
          ),
        else: :operate_mission

    with true <- scope.mission_id in [nil, mission],
         :ok <-
           Policy.authorize(scope, permission, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         {:ok, _} <- Missions.fetch_mission(scope.organization_id, mission) do
      dispatch(scope, mission, action, input)
    else
      false -> {:error, :scope_mismatch}
      {:error, _} = error -> error
    end
  end

  defp dispatch(scope, mission_id, "search", params) do
    with {:ok, params} <- exact_map(params, ["contact_search", "route_evidence"]),
         {:ok, form} <- exact_string_map(params["contact_search"], @search_fields),
         true <- is_map(params["route_evidence"]),
         {:ok, window} <- search_window(form),
         {:ok, found} <-
           ProviderScheduling.search_opportunities(
             scope.organization_id,
             mission_id,
             form["route_key"],
             window,
             expected_route: params["route_evidence"]
           ) do
      search_result(found, scope.organization_id, mission_id, form)
    else
      false -> {:error, :malformed_input}
      {:error, _} = error -> error
    end
  end

  defp dispatch(scope, mission_id, "reserve", params) do
    with {:ok, %{"token" => token}, note} <- reserve_input(params),
         {:ok, payload} <- verify_opportunity(token),
         :ok <- token_scope(payload, scope.organization_id, mission_id),
         :ok <- opportunity_current(payload),
         {:ok, route} <- token_route(payload, scope.organization_id, mission_id),
         :ok <- validate_token_route(route, payload["route"]),
         {:ok, attrs} <- reservation_attrs(payload, route),
         attrs = put_uplink_leg(attrs, scope.organization_id, mission_id, route),
         attrs = Map.put(attrs, "off_plan", off_plan(scope, note)),
         {:ok, booking} <-
           ProviderBooking.reserve(scope.organization_id, mission_id, route.provider_id, attrs) do
      {:ok, booking_result(booking)}
    end
  end

  defp dispatch(scope, mission_id, "cancel", params) do
    with {:ok, booking} <- ScheduleCancellations.execute(scope, mission_id, params),
         do: {:ok, booking_result(booking)}
  end

  defp exact_string_map(value, fields) do
    with {:ok, value} <- exact_map(value, fields),
         true <- Enum.all?(Map.values(value), &is_binary/1) do
      {:ok, value}
    else
      _invalid -> {:error, :malformed_input}
    end
  end

  defp exact_map(value, keys) when is_map(value) do
    if Enum.all?(Map.keys(value), &is_binary/1) and
         MapSet.new(Map.keys(value)) == MapSet.new(keys) do
      {:ok, value}
    else
      {:error, :malformed_input}
    end
  end

  defp exact_map(_value, _keys), do: {:error, :malformed_input}

  defp exact_ids(params, keys) do
    with {:ok, params} <- exact_map(params, keys),
         true <- Enum.all?(Map.values(params), &(is_binary(&1) and &1 != "")) do
      {:ok, params}
    else
      _invalid -> {:error, :malformed_input}
    end
  end

  defp parse_datetime(value) when is_binary(value) do
    case NaiveDateTime.from_iso8601(value) do
      {:ok, naive} -> DateTime.from_naive(naive, "Etc/UTC")
      _invalid -> {:error, :invalid_datetime}
    end
  end

  defp parse_datetime(_value), do: {:error, :invalid_datetime}

  defp search_window(params) do
    with {:ok, starts_at} <- parse_search_datetime(params["starts_at"]),
         {:ok, ends_at} <- parse_search_datetime(params["ends_at"]),
         true <- DateTime.before?(starts_at, ends_at) do
      {:ok,
       %{
         "spacecraft_id" => params["spacecraft_id"],
         "starts_at" => DateTime.to_iso8601(starts_at),
         "ends_at" => DateTime.to_iso8601(ends_at)
       }}
    else
      false -> {:error, :invalid_search_window}
      _invalid -> {:error, :invalid_search_datetime}
    end
  end

  defp parse_search_datetime(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> {:ok, datetime}
      _invalid -> parse_datetime(value)
    end
  end

  defp verify_opportunity(token) do
    case OpportunityCapability.verify(token, max_age: @opportunity_max_age_seconds) do
      {:ok, payload} when is_map(payload) ->
        case JSONBoundary.validate(payload) do
          :ok -> {:ok, payload}
          {:error, _reason} -> {:error, :malformed_opportunity_token}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp token_scope(payload, organization_id, mission_id) do
    if payload["organization_id"] == organization_id and payload["mission_id"] == mission_id,
      do: :ok,
      else: {:error, :opportunity_scope_mismatch}
  end

  defp token_route(payload, organization_id, mission_id) do
    with spacecraft_id when is_binary(spacecraft_id) <- payload["spacecraft_id"],
         route_key when is_binary(route_key) <- payload["route_key"],
         {:ok, route} <-
           ProviderScheduling.resolve_ready_downlink_route(
             organization_id,
             mission_id,
             spacecraft_id,
             route_key
           ) do
      {:ok, route}
    else
      {:error, :transport_archived} = error ->
        error

      {:error, :provider_scheduling_route_not_ready} ->
        unavailable_token_route(payload["route"], organization_id, mission_id)

      _invalid ->
        {:error, :provider_scheduling_route_not_ready}
    end
  end

  # The signed route still identifies its transport if the route was archived with it.
  defp unavailable_token_route(%{"transport_id" => id}, org, mission) when is_binary(id) do
    case TransportStore.current_route_pins(org, mission, [id]) do
      %{^id => {_version, state}} when state != "active" -> {:error, :transport_archived}
      _other -> {:error, :provider_scheduling_route_not_ready}
    end
  end

  defp unavailable_token_route(_route, _org, _mission),
    do: {:error, :provider_scheduling_route_not_ready}

  defp validate_token_route(route, signed_route) do
    if token_route(route) == signed_route, do: :ok, else: {:error, :route_changed}
  end

  defp token_route(route), do: ProviderScheduling.route_evidence(route)

  defp opportunity_current(%{
         "opportunity" => %{"expires_at" => expires, "availability" => availability}
       }) do
    with true <- is_binary(expires) and availability in ["available", "limited"],
         {:ok, deadline, _} <- DateTime.from_iso8601(expires),
         true <- DateTime.after?(deadline, DateTime.utc_now()),
         do: :ok,
         else: (_ -> {:error, :opportunity_expired_or_unavailable})
  end

  defp opportunity_current(_), do: {:error, :opportunity_expired_or_unavailable}

  @doc false
  def reservation_identity(scope, mission, %{"token" => _token} = input) do
    with {:ok, %{"token" => token}, _note} <- reserve_input(input),
         {:ok, payload} <- verify_opportunity(token),
         :ok <- token_scope(payload, scope.organization_id, mission),
         :ok <- opportunity_current(payload),
         {:ok, route} <- token_route(payload, scope.organization_id, mission),
         :ok <- validate_token_route(route, payload["route"]),
         {:ok, attrs} <- reservation_attrs(payload, route) do
      {:ok, attrs["provider_reservation_id"]}
    end
  end

  def reservation_identity(_, _, _), do: {:error, :malformed_input}

  # A reserve is `{token}` or `{token, note}` (the console's Book a pass, DECISIONS #78).
  defp reserve_input(%{"token" => token, "note" => note} = params) when map_size(params) == 2 do
    with {:ok, ids} <- exact_ids(%{"token" => token}, ["token"]),
         true <- is_nil(note) or (is_binary(note) and String.length(note) <= 500) do
      {:ok, ids, note && blank_nil(String.trim(note))}
    else
      _invalid -> {:error, :malformed_input}
    end
  end

  defp reserve_input(params) do
    with {:ok, ids} <- exact_ids(params, ["token"]), do: {:ok, ids, nil}
  end

  defp blank_nil(""), do: nil
  defp blank_nil(text), do: text

  # A booking made here belongs to no plan: who booked it, when, and why (DECISIONS #78).
  defp off_plan(scope, note),
    do: %{
      "booked_by" => scope.user && %{"kind" => "user", "id" => scope.user.user_id},
      "booked_at" => DateTime.to_iso8601(DateTime.utc_now()),
      "note" => note
    }

  # A single booking asks for the uplink leg exactly as plan execution does (#44, DECISIONS #46).
  defp put_uplink_leg(attrs, organization_id, mission_id, route) do
    case UplinkLegs.for_booking(
           organization_id,
           mission_id,
           route.spacecraft_id,
           attrs["ground_station_ref"],
           route.provider_id
         ) do
      nil -> attrs
      leg -> Map.put(attrs, "uplink", leg)
    end
  end

  defp reservation_attrs(payload, route) do
    with %{"id" => opportunity_id} = opportunity when is_binary(opportunity_id) <-
           payload["opportunity"],
         true <- is_map(payload["route"]) do
      suffix = booking_suffix(payload, route)

      {:ok,
       opportunity
       |> Map.take([
         "id",
         "ground_station_ref",
         "antenna_or_service_pool_ref",
         "starts_at",
         "ends_at"
       ])
       |> Map.put("opportunity_ref", opportunity_id)
       |> Map.put("provider_reservation_id", "provider_reservation_#{suffix}")
       |> Map.put("scheduled_contact_id", "scheduled_contact_#{suffix}")
       |> Map.put("idempotency_key", "cadence:contact:#{suffix}")
       |> Map.put("provider_version", route.provider_version)
       |> Map.put("transport_id", route.transport_id)
       |> Map.put("transport_version", route.transport_version)
       |> Map.put("service_profile_ref", route.service_profile_ref)
       |> Map.put("delivery_profile_ref", route.delivery_profile_ref)
       |> Map.put("provider_profile_id", route.provider_profile_id)
       |> Map.put("provider_profile_version", route.provider_profile_version)
       |> Map.put("routing_rule_id", route.routing_rule_id)
       |> Map.put("transport_display_name", route.transport_display_name)
       |> Map.put("service_display_name", route.service_display_name)
       |> Map.put("delivery_display_name", route.delivery_display_name)
       |> Map.put("delivery_operator_summary", route.delivery_operator_summary)
       |> Map.put("cadence_spacecraft_id", route.spacecraft_id)
       |> Map.put("provider_spacecraft_ref", route.provider_spacecraft_ref)
       |> Map.put("source_endpoint_refs", [route.source_endpoint_id])
       |> Map.put("path_template_ids", [route.path_template_id])
       |> Map.put("path_template_refs", [
         %{"path_template_id" => route.path_template_id, "version" => route.path_template_version}
       ])}
    else
      _invalid -> {:error, :malformed_opportunity_token}
    end
  end

  defp search_result(%{route: route, opportunities: opportunities} = found, org, mission, form) do
    result = %{
      "contract_version" => 1,
      "context" => %{"organization_id" => org, "mission_id" => mission},
      "search" => form,
      "route" => ProviderScheduling.route_summary(route),
      "truncated" => Map.get(found, :truncated, false),
      "opportunities" =>
        Enum.map(opportunities, fn o ->
          %{
            "id" => o["id"],
            "starts_at" => o["starts_at"],
            "ends_at" => o["ends_at"],
            "expires_at" => capability_expiry(o),
            "availability" => o["availability"],
            "synthetic" => o["synthetic"],
            "station" => o["ground_station_ref"],
            "antenna" => o["antenna_or_service_pool_ref"],
            "cost" => number(get_in(o, ["extensions", "cost"])),
            # The provider's own pass geometry when it reports one (#893), shown as its elevation.
            "max_elevation_deg" => number(get_in(o, ["extensions", "max_elevation_deg"])),
            "token" => OpportunityCapability.sign(opportunity_payload(o, route, org, mission))
          }
        end)
    }

    SearchOutputBound.bound(result)
  end

  defp capability_expiry(opportunity) do
    {:ok, provider_expiry, _} = DateTime.from_iso8601(opportunity["expires_at"])

    capability_expiry =
      DateTime.utc_now()
      |> DateTime.truncate(:second)
      |> DateTime.add(@opportunity_max_age_seconds)

    if DateTime.before?(provider_expiry, capability_expiry),
      do: DateTime.to_iso8601(provider_expiry),
      else: DateTime.to_iso8601(capability_expiry)
  end

  defp number(v) when is_number(v), do: v
  defp number(_), do: nil

  defp opportunity_payload(opportunity, route, org, mission),
    do: %{
      "organization_id" => org,
      "mission_id" => mission,
      "spacecraft_id" => route.spacecraft_id,
      "route_key" => route.route_key,
      "route" => token_route(route),
      "opportunity" =>
        Map.take(
          opportunity,
          ~w(id ground_station_ref antenna_or_service_pool_ref starts_at ends_at expires_at availability)
        )
    }

  # The identity derives from the opportunity, so a retried reserve is idempotent. Once the
  # booking at that identity has ended (canceled, rejected, failed), reserving the same slot is
  # a new booking: the identity's next generation (qa #32). Generation 1 is the original.
  @ended_states ~w(canceled rejected failed)a
  @max_generations 50

  defp booking_suffix(payload, route, generation \\ 1) do
    suffix = stable_booking_suffix(payload, generation)

    case ProviderReservations.fetch_by_idempotency_key(
           payload["organization_id"],
           payload["mission_id"],
           route.provider_id,
           "cadence:contact:#{suffix}"
         ) do
      {:ok, %{lifecycle_state: state}}
      when state in @ended_states and generation < @max_generations ->
        booking_suffix(payload, route, generation + 1)

      _live_or_new ->
        suffix
    end
  end

  defp stable_booking_suffix(payload, generation) do
    [
      payload["organization_id"],
      payload["mission_id"],
      payload["route_key"],
      payload["opportunity"]["id"]
    ]
    |> Kernel.++(if generation == 1, do: [], else: [Integer.to_string(generation)])
    |> Enum.join("|")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 24)
  end

  defp booking_result(%{provider_reservation: reservation, scheduled_contact: scheduled}) do
    %{
      "providerReservationId" => reservation.provider_reservation_id,
      "providerRevision" => reservation.provider_revision,
      "lifecycleState" => Atom.to_string(reservation.lifecycle_state),
      "scheduledContactId" => if(scheduled, do: scheduled.scheduled_contact_id, else: nil)
    }
  end
end
