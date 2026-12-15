defmodule Cadence.Control.Contacts.ActivationParticipant do
  @moduledoc """
  Contacts' part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`). It contributes no kinds.

  S1b adds the scheduler kick (`after_activation(:committed)` on the `:contacts` impact), the booked
  passes and open contacts that use a transport or station, and the reservations behind the archive
  HOLD; until then `Cadence.Control.Configuration` still does those.
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  @impl true
  def key, do: :contacts

  @impl true
  def config_kinds, do: []
end
