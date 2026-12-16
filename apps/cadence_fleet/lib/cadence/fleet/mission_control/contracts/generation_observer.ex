defmodule Cadence.Fleet.MissionControl.Contracts.GenerationObserver do
  @moduledoc """
  What another area does after the mission reconciler has applied a generation (ADR-026 section 3).
  The reconciler names no observer: they are registered in the root's composition block and run by
  `Cadence.Fleet.MissionControl.GenerationObservers`, in list order, once the generation is applied
  and its receipt recorded.

  Inversion (DEC-SP-4): config :cadence_fleet, :generation_observers

  `ctx` carries the `:activation` (a `BindingSetActivation`), the applied `:runtime_spec`, the
  `:applied_at` time and the `:previous_basis` the reconciler held before this application
  (`nil`, or `%{durable: identity, runtime: guard}`), so an observer can tell a new generation
  from a re-application of the same one.

  An observer is best effort: it must not raise, and what it returns is ignored, so it can never
  fail the application of a generation.
  """

  @type ctx :: %{
          activation: struct(),
          runtime_spec: struct(),
          applied_at: DateTime.t(),
          previous_basis: map() | nil
        }

  @callback generation_applied(ctx()) :: :ok
end
