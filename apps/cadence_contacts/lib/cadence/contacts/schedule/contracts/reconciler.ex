defmodule Cadence.Contacts.Schedule.Contracts.Reconciler do
  @moduledoc """
  What the contact scheduler calls at a wakeup: realize what is due, start, end and settle.

  Schedule is the lowest of the contact features and cannot name the engine above it, so the engine
  registers itself: `config :cadence_contacts, :contact_reconciler, Cadence.Contacts.Execution`
  (the root block and Control's `test.exs`). One module, read with `Application.fetch_env!/2` at the
  call, so an unregistered port fails loudly.
  """

  @doc "Reconciles every mission's contacts at `reference_time`."
  @callback reconcile(reference_time :: DateTime.t()) :: {:ok, map()}

  @doc "Reconciles one mission's contacts at `reference_time`."
  @callback reconcile(mission_id :: binary(), reference_time :: DateTime.t()) :: {:ok, map()}
end
