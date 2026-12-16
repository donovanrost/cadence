defmodule Cadence.Telemetry.AlarmActions.GenerationObserver do
  @moduledoc """
  Retires the alarm rules a new generation dropped. It is the alarms' observer of the mission
  reconciler (`Cadence.Fleet.MissionControl.Contracts.GenerationObserver`).

  A new generation drops the rules its plan no longer has: their open episodes clear with
  `rule_retired` and their states go (#451 T3b). Once per generation (the receipt's gate), best
  effort: a failure is logged and the next generation's run, or a restart's, repeats it (it is
  idempotent), so it never fails the application of a generation. Only a ready monitoring plan
  says what is live; a mission model with none (or an activation with no organization) retires
  nothing.
  """

  @behaviour Cadence.Fleet.MissionControl.Contracts.GenerationObserver

  require Logger

  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Models.MissionModels
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Semantics.PlanDecoder
  alias Cadence.Telemetry.Semantics

  @impl true
  def generation_applied(%{
        activation: activation,
        runtime_spec: runtime_spec,
        applied_at: applied_at,
        previous_basis: basis
      }) do
    if is_nil(basis) or basis.durable != BindingSetActivation.identity(activation) do
      retire_dropped_rules(activation, runtime_spec, applied_at)
    end

    :ok
  end

  defp retire_dropped_rules(%BindingSetActivation{organization_id: nil}, _spec, _at), do: :ok

  defp retire_dropped_rules(activation, runtime_spec, applied_at) do
    case live_groups(activation, runtime_spec, applied_at) do
      {:ok, groups} ->
        case Semantics.retire_rules(
               activation.organization_id,
               activation.mission_id,
               groups,
               activation.activation_id,
               applied_at,
               activation.generation
             ) do
          {:ok, _counts} ->
            :ok

          {:error, reason} ->
            Logger.warning(
              "retiring dropped rules failed for #{activation.mission_id}: #{inspect(reason)}"
            )
        end

      :unknown ->
        :ok
    end
  end

  # What the generation keeps, per group of spacecraft: each revision in use (a craft runs the head
  # of its composition, `GenerationReceipts.revisions_at/3`) with its own compiled monitoring plan; a
  # mission with no per-craft assignment keeps the activation's plan on every craft. Any plan that
  # is not ready, or not there, is a doubt, and a doubt retires nothing.
  @doc false
  def live_groups(activation, runtime_spec, applied_at) do
    case ActivationGenerations.revisions_at(
           activation.organization_id,
           activation.mission_id,
           applied_at
         ) do
      assignments when map_size(assignments) > 0 ->
        assignments
        |> Enum.map(fn {revision_id, spacecraft} ->
          revision_policies(activation, revision_id, spacecraft)
        end)
        |> collect_groups()

      _no_assignments ->
        collect_groups([plan_group(runtime_spec.runtime_plans, :all)])
    end
  end

  defp revision_policies(activation, revision_id, spacecraft) do
    case MissionModels.fetch_plan(
           activation.organization_id,
           activation.mission_id,
           revision_id,
           :monitoring
         ) do
      {:ok, plan} -> plan_group(%{monitoring: plan}, spacecraft)
      {:error, _not_found} -> :unknown
    end
  end

  defp plan_group(%{monitoring: %{status: :ready}} = plans, spacecraft) do
    policies =
      plans
      |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())
      |> Map.fetch!(:monitoring)
      |> Enum.map(& &1.policy_id)

    %{policies: Enum.uniq(policies), spacecraft: spacecraft}
  end

  defp plan_group(_no_ready_monitoring_plan, _spacecraft), do: :unknown

  defp collect_groups(groups) do
    if Enum.any?(groups, &(&1 == :unknown)), do: :unknown, else: {:ok, groups}
  end
end
