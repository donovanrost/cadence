import Config

# The attention sources this area owns and Contacts', as the root composes them
# (apps/cadence/config/config.exs) without the other areas' sources: this app's tests drive them
# through Cadence.Attention.Issues. A list is replaced, so Contacts' sources (its `test.exs`) are
# named again; the actors are Contacts' alone and stay as it sets them.
config :cadence_attention,
  attention_sources: [
    Cadence.Contacts.PassResolutionAttention,
    Cadence.Contacts.PassReleaseAttention,
    Cadence.Contacts.ContactSettlementAttention,
    Cadence.Contacts.ContactStartAttention,
    Cadence.Contacts.MissionRuntimeAttention,
    Cadence.Contacts.ProviderChangeAttention,
    Cadence.Contacts.IngressBackpressureAttention,
    Cadence.Contacts.ArchiveQuarantineAttention,
    Cadence.Contacts.JobOutcomeUnknownAttention,
    Cadence.Contacts.ListenerRefusalAttention,
    Cadence.ContactPlanning.PlanCoverageAttention,
    Cadence.Contacts.ScidMismatchAttention,
    Cadence.Contacts.ProviderArchiveAttention,
    Cadence.Contacts.ContactStations.QueueSource
  ]

# Contacts announces a settled or lost booking to the listeners registered here: Execution cancels
# the lost booking's contact, then Contact planning moves the plan item the booking belongs to.
config :cadence_contacts,
  booking_outcome_listeners: [
    Cadence.Contacts.Execution.LostBookingContacts,
    Cadence.ContactPlanning.Planner.BookingOutcomeListener
  ],
  contact_reconciler: Cadence.Contacts.Execution

# What other areas add to a pass: Contact planning's plan and requirement names.
config :cadence_contacts,
  pass_contributions: [Cadence.ContactPlanning.PassBooking]
