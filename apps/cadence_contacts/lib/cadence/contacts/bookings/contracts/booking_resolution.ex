defmodule Cadence.Contacts.Bookings.Contracts.BookingResolution do
  @moduledoc """
  An operator's resolution of one unconfirmed booking, as the ledger holds it: who decided what
  and when, and the conflict a later provider answer raised against it, if any. The plan that
  asked for the resolution reads it from here; the ledger row itself stays private to Contacts.
  """

  @type t :: %__MODULE__{
          booking_resolution_id: binary(),
          action: binary(),
          outcome: binary() | nil,
          provider_answer_document: map(),
          provider_reference: binary() | nil,
          note: binary() | nil,
          actor_document: map() | nil,
          conflict: binary() | nil,
          conflict_state: binary() | nil,
          inserted_at: DateTime.t()
        }

  @enforce_keys [:booking_resolution_id, :action, :inserted_at]
  defstruct [
    :booking_resolution_id,
    :action,
    :outcome,
    :provider_answer_document,
    :provider_reference,
    :note,
    :actor_document,
    :conflict,
    :conflict_state,
    :inserted_at
  ]
end
