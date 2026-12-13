defmodule Cadence.Reads.Attention do
  @moduledoc """
  A mission's "needs acknowledgment" items (DECISIONS #54), across sources: `pass_resolution`
  (booking-resolution conflicts, #53), `uplink_blocked` (a blocked pass holding command
  groups back, #58), `pass_release` (a pass whose cancel failed, so it may still be booked) and
  `contact_settlement` (an ended contact whose telemetry isn't stored yet, #71),
  `mission_runtime` (the active generation isn't applied; 2026-11-12) and `activation_apply` (an
  approved activation whose apply failed or stalled, to retry; 2026-11-13) and `provider_change`
  (a provider changed a booked pass: approve, reject or acknowledge; §11 L14) and
  `ingress_backpressure` (a contact's ingest buffer filling, or frames dropped; #83),
  `archive_quarantine` (archive entries that can never be indexed; #88), `listener_refusal`
  (connections refused on a pass's shared listener; #87, U50), `expired_group` (a command group
  whose deadline passed before all its members went out; U75, #97), `plan_coverage` (a day
  nearing its first window with nothing being booked; U61), `model_approval_withdrawn` (a craft
  on a revision whose approval was withdrawn; E2, #546) and `provider_ephemeris` (a provider that
  can't use some spacecraft's current orbit, grouped by cause; #972) and `relay_refusal` (origin craft
  whose relayed packets are being refused, grouped by relay and cause; #1211). While an
  `activation_apply` item is open it carries the cause, so `mission_runtime` stays out of the list
  and those items say `runtime_not_applied: true` instead (fe-ops: one row for one cause). Other
  mission-level sources (provider changes, for example) join by implementing the same four
  functions:
  `source/0`, `items/2`, `resolved_since/3` and `counts/2`.

  Every item carries `id` and `source`; `{source, id}` is unique. Updates publish
  `:attention_changed` on the mission's read-updates topic.
  """

  alias Cadence.Control.ActivationExecution.ApplyAttention, as: ActivationApply
  alias Cadence.Control.Commanding.Groups.ExpiredGroupAttention, as: ExpiredGroup
  alias Cadence.Control.Contacts.BookingResolutions.Attention, as: PassResolutions
  alias Cadence.Control.Contacts.ListenerRefusalAttention, as: ListenerRefusal
  alias Cadence.Control.UplinkReadiness.Attention, as: UplinkBlocked
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.ReadMemo
  alias Cadence.Reads.ArchiveQuarantineAttention, as: ArchiveQuarantine
  alias Cadence.Reads.ContactSettlementAttention, as: ContactSettlement
  alias Cadence.Reads.ContactStartAttention, as: ContactStart
  alias Cadence.Reads.IngressBackpressureAttention, as: IngressBackpressure
  alias Cadence.Reads.JobOutcomeUnknownAttention, as: JobOutcomeUnknown
  alias Cadence.Reads.MissionRuntimeAttention, as: MissionRuntime
  alias Cadence.Reads.PassReleaseAttention, as: PassRelease
  alias Cadence.Reads.PlanCoverageAttention, as: PlanCoverage
  alias Cadence.Reads.ProviderArchiveAttention, as: ProviderArchive
  alias Cadence.Reads.ProviderChangeAttention, as: ProviderChange
  alias Cadence.Reads.ProviderEphemerisAttention, as: ProviderEphemeris
  alias Cadence.Reads.RelayRefusalAttention, as: RelayRefusal
  alias Cadence.Reads.ScidMismatchAttention, as: ScidMismatch
  alias Cadence.Reads.WithdrawnApprovalAttention, as: WithdrawnApproval

  @sources [
    PassResolutions,
    UplinkBlocked,
    PassRelease,
    ContactSettlement,
    ContactStart,
    MissionRuntime,
    ActivationApply,
    ProviderChange,
    IngressBackpressure,
    ArchiveQuarantine,
    JobOutcomeUnknown,
    ListenerRefusal,
    ExpiredGroup,
    PlanCoverage,
    ScidMismatch,
    WithdrawnApproval,
    ProviderEphemeris,
    ProviderArchive,
    RelayRefusal
  ]

  # Runtime outages may suggest a next pass, but attach to the mission. Apply failures
  # attach to an activation, expiry to a command group, and coverage to a UTC day.
  # Withdrawn approvals attach to spacecraft. Ephemeris and archive findings attach to providers.
  # Pass-specific provider changes follow the other sources to preserve display order on a tie.
  @pass_sources @sources --
                  [
                    MissionRuntime,
                    ActivationApply,
                    ExpiredGroup,
                    PlanCoverage,
                    WithdrawnApproval,
                    ProviderEphemeris,
                    ProviderArchive,
                    RelayRefusal,
                    ProviderChange
                  ]
  @resolved_window_s 60

  @doc """
  Open and acknowledged items for the given pass rows. Includes provider changes after
  the pass ends and blocked uplinks matched by scheduled contact for readiness.
  """
  @spec for_passes(Scope.t(), binary(), [map()]) :: {:ok, [map()]} | {:error, term()}
  def for_passes(%Scope{}, _mission_id, []), do: {:ok, []}

  def for_passes(%Scope{} = scope, mission_id, passes) do
    with :ok <- authorize(scope, mission_id) do
      reservations = MapSet.new(passes, & &1.id)

      contacts =
        MapSet.new(
          for pass <- passes, is_binary(pass.scheduled_contact_id), do: pass.scheduled_contact_id
        )

      org = scope.organization_id

      items =
        for source <- @pass_sources ++ [ProviderChange],
            item <- pass_items(source, org, mission_id),
            attached_to_pass?(source, item, reservations, contacts),
            do: item

      {:ok, items}
    end
  end

  defp pass_items(ProviderChange, org, mission_id), do: ProviderChange.pass_items(org, mission_id)
  defp pass_items(source, org, mission_id), do: source.items(org, mission_id)

  defp attached_to_pass?(UplinkBlocked, item, _reservations, contacts),
    do: MapSet.member?(contacts, item.contact_id)

  defp attached_to_pass?(_source, item, reservations, _contacts),
    do: MapSet.member?(reservations, Map.get(item, :provider_reservation_id))

  @doc """
  `{items, resolved, counts}`: open and acknowledged items, those resolved in the last 60 s
  (for the fade-out) and `%{open, acknowledged}`. Option `:now`.
  """
  @spec load(Scope.t(), binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def load(%Scope{} = scope, mission_id, opts \\ []) do
    with :ok <- authorize(scope, mission_id) do
      org = scope.organization_id
      now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
      since = DateTime.add(now, -@resolved_window_s, :second)

      # One memo per load, so a source (plan_coverage) reads once for its items, resolutions and
      # counts. Nothing here writes.
      ReadMemo.with_memo(fn ->
        {:ok,
         %{
           items:
             @sources
             |> Enum.flat_map(&source_items(&1, org, mission_id, now))
             |> one_row_per_cause(),
           resolved: Enum.flat_map(@sources, &source_resolved(&1, org, mission_id, since, now)),
           counts: counts(org, mission_id, now)
         }}
      end)
    end
  end

  @doc "Open and acknowledged counts across sources; cheap enough for `/counts`."
  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: non_neg_integer()}
  def counts(org, mission_id), do: counts(org, mission_id, DateTime.utc_now())

  defp counts(org, mission_id, now) do
    by_source =
      ReadMemo.with_memo(fn ->
        Map.new(@sources, &{&1, source_counts(&1, org, mission_id, now)})
      end)

    by_source
    |> Map.drop(if by_source[ActivationApply].open > 0, do: [MissionRuntime], else: [])
    |> Map.values()
    |> Enum.reduce(%{open: 0, acknowledged: 0}, fn counts, acc ->
      Map.merge(acc, counts, fn _key, a, b -> a + b end)
    end)
  end

  defp source_items(ProviderArchive, org, mission, now),
    do: ProviderArchive.items(org, mission, now)

  defp source_items(source, org, mission, _now), do: source.items(org, mission)

  defp source_resolved(ProviderArchive, org, mission, since, now),
    do: ProviderArchive.resolved_since(org, mission, since, now)

  defp source_resolved(source, org, mission, since, _now),
    do: source.resolved_since(org, mission, since)

  defp source_counts(ProviderArchive, org, mission, now),
    do: ProviderArchive.counts(org, mission, now)

  defp source_counts(source, org, mission, _now), do: source.counts(org, mission)

  @doc false
  def one_row_per_cause(items) do
    runtime = MissionRuntime.source()
    apply = ActivationApply.source()

    if Enum.any?(items, &(&1.source == apply)) do
      runtime_not_applied? = Enum.any?(items, &(&1.source == runtime))

      items
      |> Enum.reject(&(&1.source == runtime))
      |> Enum.map(&flag_runtime(&1, apply, runtime_not_applied?))
    else
      items
    end
  end

  defp flag_runtime(%{source: source} = item, source, runtime_not_applied?),
    do: Map.put(item, :runtime_not_applied, runtime_not_applied?)

  defp flag_runtime(item, _apply, _runtime_not_applied?), do: item

  defp authorize(scope, mission_id),
    do:
      Policy.authorize(scope, :operate_mission, %{
        organization_id: scope.organization_id,
        mission_id: mission_id
      })
end
