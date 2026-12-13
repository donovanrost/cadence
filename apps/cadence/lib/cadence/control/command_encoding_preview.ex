defmodule Cadence.Control.CommandEncodingPreview do
  @moduledoc """
  The bytes a command group's stacked commands would release (M24, Approve A3): each command's encoded payload,
  produced exactly as release produces it (`Commanding.release_command_queue_entry`): the
  request's own model revision basis (`RequestValidation.resolve_basis`) and its resolved
  argument values, through `Control.Commanding.encode_command`.

  It never encodes against another revision. When the request's revision isn't the active one
  any more, release would fail closed, and so does the preview (`:revision_not_active` /
  `:revision_superseded`). The bytes are the command payload before transport framing (no TC
  frame, segment or CLTU around it); nothing is transmitted.
  """

  alias Cadence.Control.Commanding, as: ControlCommanding
  alias Cadence.Control.Commanding.Groups.GroupStore
  alias Cadence.Management.Commanding, as: ManagementCommanding
  alias Cadence.Management.Commanding.RequestValidation
  alias Cadence.Platform.Auth.Scope

  # todo(authz): Cedar should decide who may see encoded command bytes (today: anyone who may
  # review the mission's requests, :operate_mission since #62).
  @doc """
  What each stacked command of a group would radiate, as its first target's request encodes it
  (the same values for every target): one entry per stack position, in stack order, each either
  `outcome: "encoded"` with the bytes or `outcome: "unavailable"` with why not. The command bases
  are read once per distinct revision and command, not once per request.

  Scope: the caller must be allowed to operate the mission (`ManagementCommanding.authorize/2`),
  and the group is looked up under the scope's organization and the path's mission.
  """
  @spec for_group(Scope.t(), binary(), binary()) ::
          {:ok, [map()]} | {:error, :forbidden | :command_group_not_found}
  def for_group(%Scope{} = scope, mission_id, group_id) do
    organization_id = scope.organization_id

    with :ok <- authorize(scope, mission_id),
         {:ok, group} <- GroupStore.fetch(organization_id, mission_id, group_id) do
      first = group.targets |> Enum.map(& &1["index"]) |> Enum.min(fn -> nil end)

      members =
        if first,
          do: GroupStore.members_at(organization_id, mission_id, group_id, [first], nil),
          else: []

      bases = RequestValidation.resolve_keyed(organization_id, mission_id, members)

      {:ok,
       members
       |> Enum.sort_by(& &1.group_slot.position)
       |> Enum.map(&entry(&1, bases))}
    end
  end

  defp entry(request, bases) do
    base = %{
      position: request.group_slot.position,
      command_request_id: request.command_request_id,
      command_id: request.command_id
    }

    result =
      with {:ok, basis} <-
             basis(Map.get(bases, {request.mission_model_revision_id, request.command_id})) do
        encode(basis, request)
      end

    case result do
      {:ok, encoded} ->
        Map.merge(base, %{
          outcome: "encoded",
          scope: "command_payload",
          size_bytes: encoded.size_bytes,
          hex: Base.encode16(encoded.binary, case: :upper),
          base64: encoded.base64,
          reason: nil,
          detail: nil
        })

      {:error, {:encode_unavailable, reason, detail}} ->
        Map.merge(base, %{
          outcome: "unavailable",
          scope: nil,
          size_bytes: nil,
          hex: nil,
          base64: nil,
          reason: reason,
          detail: detail
        })
    end
  end

  defp authorize(scope, mission_id) do
    case ManagementCommanding.authorize(scope, mission_id) do
      {:ok, _fresh, _} -> :ok
      _denied -> {:error, :forbidden}
    end
  end

  defp basis({:ok, basis}), do: {:ok, basis}

  defp basis({:error, {:mission_model_revision_mismatch, _requested, active}}),
    do: {:error, {:encode_unavailable, :revision_superseded, active}}

  defp basis({:error, {:mission_model_revision_not_active, _requested}}),
    do: {:error, {:encode_unavailable, :revision_not_active, nil}}

  defp basis({:error, reason}),
    do: {:error, {:encode_unavailable, :basis_unavailable, describe(reason)}}

  defp basis(nil), do: {:error, {:encode_unavailable, :basis_unavailable, nil}}

  defp encode(basis, request) do
    case ControlCommanding.encode_command(
           basis.runtime_definition,
           request.resolved_argument_values || %{}
         ) do
      {:ok, encoded} -> {:ok, encoded}
      {:error, reason} -> {:error, {:encode_unavailable, :encode_failed, describe(reason)}}
    end
  end

  defp describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp describe({reason, _detail}) when is_atom(reason), do: Atom.to_string(reason)
  defp describe(_reason), do: nil
end
