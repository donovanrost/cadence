defmodule CadenceWeb.Console.Fleet.ConfigLive do
  @moduledoc """
  Change-set live relays for `CadenceWeb.Console.Workspace.MissionChannel`: `config_runtime`
  and `change_set_progress`, both from the mission's configuration topic. Joining subscribes
  that one topic; no configuration is read per socket, and the message names its change set.
  """

  alias Cadence.Fleet.Configuration
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias Phoenix.Socket

  @pubsub Cadence.PubSub

  @spec join(Socket.t()) :: Socket.t()
  def join(socket) do
    %{organization_id: org, mission_id: mission} = socket.assigns
    :ok = Phoenix.PubSub.subscribe(@pubsub, Configuration.runtime_topic(org, mission))
    socket
  end

  @spec progress_payload(binary(), map()) :: map()
  def progress_payload(set_id, step),
    do: Map.put(ConfigJSON.encode(step), "change_set_id", set_id)

  @spec runtime_payload(map()) :: map()
  def runtime_payload(runtime), do: ConfigJSON.encode(runtime)
end
