defmodule Cadence.Control.Commanding.ReleaseTargetGuard do
  @moduledoc """
  SAFETY (qa #38, DECISIONS #66): a command is released only over its target spacecraft's own
  contact, uplink path and gateway. The target is the spacecraft of the request's source
  endpoint. Each piece must belong to it:

  - the realized contact: every source endpoint it serves is the target's, and it serves some;
  - the uplink path: its own source endpoint is the target's, or (when it has none) the
    routing rule it was materialized from targets that spacecraft; a path that names neither
    is refused;
  - the gateway binding: it carries a SCID (an integer, or a string that is exactly one), and
    it is the target's SCID. A binding without one is refused (`uplink_gateway_scid_unknown`),
    as is a target spacecraft without one (`release_target_scid_unknown`).

  Anything that can't be resolved is refused (fail closed). An archived target spacecraft is
  refused too (`spacecraft_archived`, L22): nothing is sent to a spacecraft nobody lists.
  """

  alias Cadence.Control.Contacts.Contracts.RealizedContact
  alias Cadence.Management.Comms.RoutingRuleStore
  alias Cadence.Management.Contacts.Contracts.{Path, TransportBinding}
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.SpacecraftStore

  @type reason ::
          {:release_target_spacecraft_unknown, binary()}
          | {:release_contact_not_target_spacecraft, binary()}
          | {:release_path_not_target_spacecraft, binary()}
          | {:release_gateway_not_target_spacecraft, binary()}
          | {:uplink_gateway_scid_unknown, binary()}
          | {:release_target_scid_unknown, binary()}
          | {:spacecraft_archived, binary()}

  @doc "The spacecraft a source endpoint belongs to."
  @spec target(binary(), binary(), binary()) :: {:ok, binary()} | {:error, reason()}
  def target(org, mission, source_endpoint_ref) do
    case SourceEndpoints.fetch_source_endpoint(org, mission, source_endpoint_ref) do
      {:ok, %{spacecraft_id: id}} when is_binary(id) -> {:ok, id}
      _unknown -> {:error, {:release_target_spacecraft_unknown, source_endpoint_ref}}
    end
  end

  @doc "Refuses an archived target spacecraft (L22). An unknown one is left to the other checks."
  @spec live(binary(), binary(), binary()) :: :ok | {:error, reason()}
  def live(org, mission, target) do
    case SpacecraftStore.fetch_spacecraft(org, mission, target) do
      {:ok, %{lifecycle_state: :archived}} -> {:error, {:spacecraft_archived, target}}
      _active_or_unknown -> :ok
    end
  end

  @doc "`live/3` for the spacecraft of a request's source endpoint."
  @spec live_request(binary(), binary(), binary()) :: :ok | {:error, reason()}
  def live_request(org, mission, source_endpoint_ref) do
    case target(org, mission, source_endpoint_ref) do
      {:ok, target} -> live(org, mission, target)
      {:error, _unknown} -> :ok
    end
  end

  @doc "Whether the contact serves only the target spacecraft (and serves it)."
  @spec contact(binary(), binary(), binary(), RealizedContact.t()) :: :ok | {:error, reason()}
  def contact(org, mission, target, %RealizedContact{} = contact) do
    owners = owners(org, mission, contact.source_endpoint_refs)
    contact_owned(target, contact, owners)
  end

  @doc """
  `contact/4` for many contacts against one set of endpoint owners read once (`owners/3` over
  every contact's `source_endpoint_refs`): the same rule, no read per contact.
  """
  @spec contact_owned(binary(), RealizedContact.t(), %{binary() => binary()}) ::
          :ok | {:error, reason()}
  def contact_owned(target, %RealizedContact{} = contact, owners) do
    refs = Enum.map(contact.source_endpoint_refs, &Map.get(owners, &1))

    if refs != [] and Enum.all?(refs, &(&1 == target)),
      do: :ok,
      else: {:error, {:release_contact_not_target_spacecraft, contact.realized_contact_id}}
  end

  @doc "The spacecraft of each source endpoint, in one read: `%{source_endpoint_id => spacecraft_id}`."
  @spec owners(binary(), binary(), [binary()]) :: %{binary() => binary()}
  def owners(org, mission, refs), do: SourceEndpoints.spacecraft_ids(org, mission, refs)

  @doc "Every check, for one release target."
  @spec check(binary(), binary(), binary(), RealizedContact.t(), Path.t(), TransportBinding.t()) ::
          :ok | {:error, reason()}
  def check(org, mission, source_endpoint_ref, contact, path, binding) do
    with {:ok, target} <- target(org, mission, source_endpoint_ref),
         :ok <- live(org, mission, target),
         :ok <- contact(org, mission, target, contact),
         :ok <- path(org, mission, target, path) do
      gateway(org, mission, target, binding)
    end
  end

  defp path(org, mission, target, %Path{source_endpoint_ref: ref} = path) when is_binary(ref) do
    if endpoint_owner(org, mission, ref) == target,
      do: :ok,
      else: {:error, {:release_path_not_target_spacecraft, path.path_id}}
  end

  defp path(org, mission, target, %Path{} = path) do
    with rule_id when is_binary(rule_id) <-
           (path.metadata || %{})["materialized_from_routing_rule_id"],
         {:ok, %{spacecraft_id: ^target}} <-
           RoutingRuleStore.fetch_routing_rule(org, mission, rule_id) do
      :ok
    else
      _not_the_target -> {:error, {:release_path_not_target_spacecraft, path.path_id}}
    end
  end

  defp gateway(org, mission, target, %TransportBinding{} = binding) do
    with {:ok, scid} <- binding_scid(binding.configuration),
         {:ok, %{scid: target_scid}} when is_integer(target_scid) <-
           SpacecraftStore.fetch_spacecraft(org, mission, target) do
      if scid == target_scid,
        do: :ok,
        else: {:error, {:release_gateway_not_target_spacecraft, binding.transport_binding_id}}
    else
      :unknown -> {:error, {:uplink_gateway_scid_unknown, binding.transport_binding_id}}
      _no_target_scid -> {:error, {:release_target_scid_unknown, target}}
    end
  end

  # The binding's SCID, exactly: an integer, or a string that is one whole integer.
  defp binding_scid(%{"scid" => scid}), do: parse_scid(scid)
  defp binding_scid(%{scid: scid}), do: parse_scid(scid)
  defp binding_scid(_configuration), do: :unknown

  defp parse_scid(scid) when is_integer(scid), do: {:ok, scid}

  defp parse_scid(scid) when is_binary(scid) do
    case Integer.parse(scid) do
      {parsed, ""} -> {:ok, parsed}
      _unparseable -> :unknown
    end
  end

  defp parse_scid(_other), do: :unknown

  defp endpoint_owner(org, mission, ref) do
    case SourceEndpoints.fetch_source_endpoint(org, mission, ref) do
      {:ok, %{spacecraft_id: id}} -> id
      _unknown -> nil
    end
  end
end
