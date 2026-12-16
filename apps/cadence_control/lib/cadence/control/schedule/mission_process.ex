defmodule Cadence.Control.Schedule.MissionProcess do
  @moduledoc """
  The contact scheduler as a mission process: one scheduler per mission, unless the mission
  supervisor was started without it (`:start_contact_scheduler?`). Registered in
  `config :cadence_control, :mission_processes`; its options come from `:contact_scheduler_opts`,
  over `config :cadence_control, :contact_scheduler`.
  """

  @behaviour Cadence.Fleet.MissionControl.Contracts.MissionProcess

  alias Cadence.Control.Schedule
  alias Cadence.Fleet.MissionControl.MissionRuntime

  @impl true
  def key, do: :contact_scheduler

  @impl true
  def child_spec(mission_id, ctx) do
    runtime_opts = normalize_options(ctx.runtime_opts)

    if Keyword.fetch!(runtime_opts, :start_contact_scheduler?) do
      {Cadence.Control.Schedule.Scheduler,
       runtime_opts
       |> Keyword.fetch!(:contact_scheduler_opts)
       |> Keyword.put(:mission_id, mission_id)
       |> Keyword.put(:process_namespace, ctx.process_namespace)
       |> Keyword.put(
         :name,
         MissionRuntime.contact_scheduler_name(ctx.process_namespace, mission_id)
       )}
    end
  end

  @impl true
  def await_settled(ctx, mission_id) do
    ctx.process_namespace
    |> MissionRuntime.contact_scheduler_name(mission_id)
    |> Schedule.await_scheduler_settled()
  end

  defp normalize_options(runtime_opts) do
    case {
      Keyword.fetch(runtime_opts, :start_contact_scheduler?),
      Keyword.fetch(runtime_opts, :contact_scheduler_opts)
    } do
      {{:ok, _enabled?}, {:ok, _scheduler_opts}} ->
        runtime_opts

      _incomplete ->
        config = Application.get_env(:cadence_control, :contact_scheduler, [])

        runtime_opts
        |> Keyword.put_new(:start_contact_scheduler?, Keyword.get(config, :enabled, true))
        |> Keyword.put(
          :contact_scheduler_opts,
          Keyword.merge(config, Keyword.get(runtime_opts, :contact_scheduler_opts, []))
        )
    end
  end
end
