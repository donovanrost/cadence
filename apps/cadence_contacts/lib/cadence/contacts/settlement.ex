defmodule Cadence.Contacts.Settlement do
  @moduledoc """
  Control's boundary for what is recorded after a contact ends: settlement, pass results, SCID
  mismatch, journal retention and the listener refusals. It calls only `Schedule` and `Bookings`.
  """

  alias Cadence.Contacts.Schedule.Runtime

  alias Cadence.Contacts.Settlement.{
    AttentionActions,
    JournalReclaim,
    ListenerRefusals,
    PassResults,
    ScidMismatch
  }

  alias Cadence.Contacts.Schedule.Contracts.RealizedContact

  @doc "Whether a contact that failed to start is missed; see `AttentionActions.start_window_state/3`."
  def contact_start_window_state(contact, reservation, now),
    do: AttentionActions.start_window_state(contact, reservation, now)

  @doc "How long a settled contact's journal stays on disk."
  @spec journal_retention_ms() :: pos_integer()
  def journal_retention_ms, do: JournalReclaim.retention_ms()

  @doc "Second connections the shared listener refused during a contact; nil when none recorded."
  @spec second_connections_refused(binary(), binary(), binary()) :: non_neg_integer() | nil
  def second_connections_refused(organization_id, mission_id, realized_contact_id),
    do:
      ListenerRefusals.second_connections_refused(
        organization_id,
        mission_id,
        realized_contact_id
      )

  @doc "The mission's shared-listener adapters and their refusal windows (live, ux U50)."
  @spec listener_refusals(binary()) :: [map()]
  def listener_refusals(mission_id), do: Runtime.listener_refusals(mission_id)

  @doc "A realized contact's frame-SCID mismatch entries; see `ScidMismatch.entries/1`."
  def scid_mismatch_entries(%RealizedContact{} = contact), do: ScidMismatch.entries(contact)

  @doc "Whether most of the contact's checked frames were refused; see `ScidMismatch.most?/1`."
  def scid_mismatch_most?(entries), do: ScidMismatch.most?(entries)

  @doc "Whether the contact's settlement raised the item; see `ScidMismatch.raised?/1`."
  def scid_mismatch_raised?(%RealizedContact{} = contact), do: ScidMismatch.raised?(contact)

  @doc "Where the item stands at `now`; see `ScidMismatch.lifecycle/2`."
  def scid_mismatch_lifecycle(%RealizedContact{} = contact, now),
    do: ScidMismatch.lifecycle(contact, now)

  @doc "Seconds after settle that an unseen item retires; see `ScidMismatch.retire_after_s/0`."
  def scid_mismatch_retire_after_s, do: ScidMismatch.retire_after_s()

  @doc "Records the provider result of passes past LOS or canceled; see `PassResults.close_out/2`."
  def close_out_pass_results(organization_id, opts \\ []),
    do: PassResults.close_out(organization_id, opts)
end
