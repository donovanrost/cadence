defmodule Cadence.Platform.Application do
  @moduledoc """
  The Platform layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Platform.Supervisor` from the layer's own `Cadence.Platform.Composition`, so the
  repo, the pub/sub, the event bus and the layer's caches are up before any layer above starts.

  The application knows no layer above it. What spans layers (the drain, the retention rules that
  need Data's windows, the environment-admin reconcile after every layer is up) stays with the
  composition root.
  """

  use Application

  alias Cadence.Platform.Composition
  alias Cadence.Platform.Observability

  @impl true
  def start(_type, _args) do
    Observability.setup_repo_tracing()

    Cadence.Platform.Supervisor.start_link(composition: Composition.from_application())
  end
end
