defmodule Cadence.GroundNetwork.DeliveryListeners do
  @moduledoc """
  Control's side of inbound delivery authorization.

  A listening delivery binding accepts peers only on an authorization control derives from
  management's transport and credential rows (`Eligibility`), hands to data in the contact's
  runtime spec (`authorizations_for_contact/1`) and keeps current while the contact runs
  (`Reconciler`). Data applies what it is given and never reads management configuration.

  The authorization is leased (see `Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorization`):
  a control outage longer than the lease drops live listener peers, as a database outage did when
  the listener read the rows itself.
  """

  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.DeliveryListeners.{Eligibility, Reconciler}
  alias Cadence.GroundNetwork.ProviderDeliveryGenerations
  alias Cadence.MissionRuntime.ProviderAdapters
  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{ListenerAuthorization, ListenerBinding}

  @doc """
  The supervision child that keeps one mission's running listeners current: a
  `Cadence.GroundNetwork.DeliveryListeners.Reconciler`, which `Cadence.Fleet.MissionControl.MissionRuntime` starts
  beside the mission's other reconcilers. Options as the reconciler documents them.
  """
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts), do: Supervisor.child_spec({Reconciler, opts}, [])

  @doc """
  The authorizations a realized contact's listening bindings start with, by provider binding id.

  A binding that cannot be resolved yields an ineligible authorization, so its adapter fails
  closed at start. A contact with listening bindings also tells the mission's reconciler to watch
  its organization's configuration changes.
  """
  @spec authorizations_for_contact(map()) :: %{optional(binary()) => ListenerAuthorization.t()}
  def authorizations_for_contact(%{organization_id: org, mission_id: mission, paths: paths})
      when is_binary(org) do
    authorizations =
      for path <- paths,
          provider_binding <- path.provider_bindings,
          {:ok, binding} <- [listener_binding(provider_binding, org, mission)],
          reduce: %{} do
        acc ->
          Map.put_new_lazy(acc, provider_binding.provider_binding_id, fn -> resolve(binding) end)
      end

    if authorizations != %{}, do: Reconciler.watch(org, mission)
    authorizations
  end

  def authorizations_for_contact(_contact), do: %{}

  defp listener_binding(provider_binding, org, mission) do
    ProviderAdapters.listener_binding(
      provider_binding.adapter_key,
      org,
      mission,
      provider_binding.configuration,
      provider_binding.metadata
    )
  end

  @doc """
  Reads management for one binding (the transport, then the credential generations when the
  transport binds it as an mTLS listener) and evaluates it at `now`.
  """
  @spec resolve(ListenerBinding.t(), DateTime.t()) :: ListenerAuthorization.t()
  def resolve(%ListenerBinding{} = binding, now \\ DateTime.utc_now()) do
    transport =
      Comms.transport(binding.organization_id, binding.mission_id, binding.delivery_binding_id)

    generations =
      if Eligibility.reads_generations?(binding, transport) do
        ProviderDeliveryGenerations.generations(
          binding.organization_id,
          binding.mission_id,
          binding.provider_id,
          binding.delivery_binding_id,
          binding.credential_ref
        )
      end

    Eligibility.evaluate(binding, transport, generations, now)
  end
end
