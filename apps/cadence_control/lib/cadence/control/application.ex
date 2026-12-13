defmodule Cadence.Control.Application do
  @moduledoc """
  The Control layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Control.Supervisor` (Control's root, from the layer's own `Cadence.Control.Composition`)
  and Control's two maintenance sweepers, after `:cadence_platform`, `:cadence_management` and
  `:cadence_data` and before any layer above.

  The application knows no layer above it. A malformed or too-wide provider outbound allowlist
  stops the node here, not on each call. The sweepers (the daily predicted-pass extension, #891,
  and the retry sweep for failed ephemeris uploads, #968) enqueue durable jobs and start after
  Control's root, as they did under the root application's supervisor. The root application
  stops `Cadence.Control.Supervisor` in its drain callback, before it closes Data's admission.
  """

  use Application

  alias Cadence.Control.Composition
  alias Cadence.Control.Contacts.ProviderClients.OutboundGuard

  @supervisor Cadence.Control.ApplicationSupervisor

  @impl true
  def start(_type, _args) do
    OutboundGuard.validate_config!()

    control_supervisor_opts =
      :cadence_control
      |> Application.get_env(:control_supervisor, [])
      |> Keyword.put(:composition, Composition.from_application())

    children =
      [{Cadence.Control.Supervisor, control_supervisor_opts}] ++
        pass_prediction_children() ++ ephemeris_upload_children()

    Supervisor.start_link(children, strategy: :one_for_one, name: @supervisor)
  end

  # The daily predicted-pass extension and prune (#891); jobs do the work.
  defp pass_prediction_children do
    config = Application.get_env(:cadence_control, :pass_prediction_maintenance, [])

    if Keyword.get(config, :enabled?, true),
      do: [
        {Cadence.Control.PassPrediction.Maintenance, Keyword.delete(config, :enabled?)}
      ],
      else: []
  end

  # The retry sweep for failed ephemeris uploads (#968); jobs do the work.
  defp ephemeris_upload_children do
    config = Application.get_env(:cadence_control, :ephemeris_upload_retries, [])

    if Keyword.get(config, :enabled?, true),
      do: [
        {Cadence.Control.Providers.EphemerisUploads.Retrier, Keyword.delete(config, :enabled?)}
      ],
      else: []
  end
end
