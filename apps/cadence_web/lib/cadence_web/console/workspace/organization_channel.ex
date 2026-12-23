defmodule CadenceWeb.Console.Workspace.OrganizationChannel do
  @moduledoc """
  `organization:<organization_id>`: live change notifications for organization-level screens
  (R108c). Today one resource: `audit`, pushed when a build of the organization's audit log ends,
  so an open Audit log refetches instead of waiting for a poll.

  Same `invalidate` push as `mission:<id>` (resources, empty `scopes`). Join authorization is the
  audit read's: organization admins (`:read_organization`). A refused join returns
  `{"reason": "organization_not_found"}`. Contract: `docs/apogee/api/realtime.md`.
  """

  use Phoenix.Channel

  alias Cadence.Platform.{Policy, ScopedReadUpdates}
  alias CadenceWeb.Console.{Access, ChannelAccess}

  # The read-update events and the `invalidate` resource each becomes.
  @read_update_resources %{audit_built: "audit"}

  @doc false
  def read_update_resources, do: @read_update_resources

  @doc "Resource names the channel can emit in `invalidate` payloads."
  @spec resources() :: [binary()]
  def resources, do: @read_update_resources |> Map.values() |> Enum.sort()

  @impl true
  def join("organization:" <> organization_id, _payload, socket) do
    credentials = Access.fresh(socket.assigns.console_credentials)

    case authorize(credentials, organization_id) do
      :ok ->
        Enum.each(Map.keys(@read_update_resources), fn event ->
          :ok = ScopedReadUpdates.subscribe(event, organization_id, nil)
        end)

        {:ok, %{organization_id: organization_id, resources: resources()},
         socket |> assign(organization_id: organization_id) |> ChannelAccess.watch()}

      :error ->
        {:error, %{reason: "organization_not_found"}}
    end
  end

  @impl true
  # The person's access changed (#1153): re-check, and close if they can no longer read the audit.
  def handle_info({:access_changed, _user_id}, socket), do: recheck(socket)
  def handle_info(:admin_mode_expired, socket), do: recheck(socket)

  def handle_info({event, organization_id, nil}, socket)
      when is_map_key(@read_update_resources, event) do
    if organization_id == socket.assigns.organization_id,
      do:
        push(socket, "invalidate", %{
          resources: [Map.fetch!(@read_update_resources, event)],
          scopes: %{}
        })

    {:noreply, socket}
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  defp recheck(socket) do
    credentials = Access.fresh(socket.assigns.console_credentials)

    case authorize(credentials, socket.assigns.organization_id) do
      :ok -> {:noreply, socket}
      :error -> {:stop, {:shutdown, :access_revoked}, socket}
    end
  end

  defp authorize(credentials, organization_id) do
    with {:ok, scope} <-
           Access.authenticate(Map.put(credentials, :current_organization_id, organization_id)),
         true <- scope.organization_id == organization_id,
         :ok <- Policy.authorize(scope, :read_organization, %{organization_id: organization_id}) do
      :ok
    else
      _refused -> :error
    end
  end
end
