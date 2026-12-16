defmodule Cadence.Reads.AppStatus do
  @moduledoc """
  One application's status at one scope, for the console Apps list (A1):
  `%{state, label, version}`.

  - `active`: installed and its status loads.
  - `not_installed`: no installation row, or uninstalled. `disabled`: installed then disabled.
  - `activation_pending`: installed with an approval-pending activation request for its binding
    set (only applications that declare `requests_activation` do (telemetry decom today); L10 approves it). At a spacecraft, only a
    request naming that spacecraft (or none) counts.
  - `failed`: installed but its status can't be loaded.

  `label` is the app's own status words (`Cadence.Reads.AppStatus.Status.label`, e.g. "Monitoring")
  or nil; `version` is the installed version. While `activation_pending`, `activation_request` is
  `%{requested_by: %{name} | nil, requested_at}` (ux #77: "requested by Mira K. at 02:10Z").
  Callers authorize first; the status providers authorize again.
  """

  alias Cadence.Platform.Accounts

  alias Cadence.Management.Activations
  alias Cadence.Management.Applications, as: ManagedApplications
  alias Cadence.Management.Applications.Contracts.{ApplicationDefinition, ConsoleContext}
  alias Cadence.Management.RequestSpacecraft
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Reads.Applications

  @type t :: %{state: atom(), label: binary() | nil, version: binary() | nil}

  @spec status(Scope.t(), ApplicationDefinition.t(), struct() | nil, ConsoleContext.t()) :: t()
  def status(
        %Scope{} = scope,
        %ApplicationDefinition{} = definition,
        installation,
        console_context
      ) do
    cond do
      is_nil(installation) or installation.lifecycle_state == :uninstalled ->
        %{state: :not_installed, label: nil, version: nil}

      installation.lifecycle_state == :disabled ->
        %{state: :disabled, label: nil, version: installation.application_version}

      true ->
        installed(scope, definition, console_context, installation.application_version)
    end
  end

  defp installed(scope, definition, console_context, version) do
    case pending_request(scope, definition, console_context) do
      %{} = request ->
        scope
        |> loaded(definition, console_context, :activation_pending, version)
        |> Map.put(:activation_request, %{
          requested_by: requester(scope.organization_id, request),
          requested_at: request.requested_at
        })

      nil ->
        loaded(scope, definition, console_context, :active, version)
    end
  end

  # #471 (#146's rule): the requester is named only while an active member of the request's
  # organization, never by email; otherwise there's no name to show.
  defp requester(org, %{requester_actor_kind: kind, requester_actor_id: id})
       when kind in [:user, "user"] and is_binary(id) and is_binary(org) do
    case Accounts.member_display_names(org, [id]) do
      %{^id => name} -> %{name: name}
      _not_named -> nil
    end
  end

  defp requester(_org, _request), do: nil

  defp loaded(scope, definition, console_context, state, version) do
    case Applications.load_status(scope, definition, console_context) do
      {:ok, status} -> %{state: state, label: status.label, version: version}
      {:error, _unavailable} -> %{state: :failed, label: nil, version: version}
    end
  end

  # The mission-wide binding set's pending request belongs to the applications that
  # `requests_activation` (telemetry decom today). At a spacecraft
  # (L19), only a request that touches it counts: one naming that spacecraft, or naming none
  # (a mission-wide composition).
  defp pending_request(
         scope,
         %ApplicationDefinition{requests_activation: requests?},
         %ConsoleContext{
           mission_id: mission_id,
           spacecraft_id: spacecraft_id
         }
       )
       when is_binary(mission_id) do
    with true <- requests?,
         {:ok, requests} <-
           Activations.list(scope, mission_id,
             state: :approval_pending,
             binding_set_id: ManagedApplications.mission_binding_set_id(mission_id),
             limit: 50
           ) do
      Enum.find(requests, touches?(scope.organization_id, mission_id, requests, spacecraft_id))
    else
      _none -> nil
    end
  end

  defp pending_request(_scope, _definition, _console_context), do: nil

  defp touches?(_org, _mission_id, _requests, nil), do: fn _request -> true end

  # Two queries however many requests there are (#734), not one per request.
  defp touches?(org, mission_id, requests, spacecraft_id),
    do: RequestSpacecraft.touching(org, mission_id, requests, spacecraft_id)
end
