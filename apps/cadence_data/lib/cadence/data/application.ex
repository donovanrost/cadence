defmodule Cadence.Data.Application do
  @moduledoc """
  The Data layer's OTP application (ADR-025 section 2, S0 design 2.2): it starts
  `Cadence.Data.Supervisor` from the layer's own `Cadence.Data.Composition`, after
  `:cadence_platform` and before any layer above.

  The application knows no layer above it. Control and Reads build their own supervisors from the
  values the root composition passes them, and the root stops Control and closes Data's admission
  in its drain callback (`Cadence.Application`).
  """

  use Application

  alias Cadence.Data.Composition

  @impl true
  def start(_type, _args) do
    Cadence.Data.Supervisor.start_link(composition: Composition.from_application())
  end
end
