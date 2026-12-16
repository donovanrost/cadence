defmodule Cadence.Contacts.PassContributions.Contracts.PassContribution do
  @moduledoc """
  What an area adds to a pass: the console's pass rows, a pass's detail, and the wire `attention`
  object of an attention item.

  Contacts owns the pass; Commanding owns its uplink readiness and the queued commands, and Contact
  planning owns the plan and requirement it was booked from. Each implements this behaviour and the
  deployment registers the module in `config :cadence_contacts, :pass_contributions`, so the pass read
  names none of them. A deployment without one leaves it out and its fields are absent.

  Inversion (DEC-SP-4): config :cadence_contacts, :pass_contributions

  `decorate/3` is a batch call: one read for the whole page of passes, never one per pass. It
  answers a map keyed by the pass row's `id`, and the entry of a pass is merged into the row.
  `:list` is the console's pass list (and the row of a pass detail); `:detail` is what only the
  detail of one pass carries. `request.attention` is the attention items already read for the page,
  so a contribution picks its own source instead of reading again.

  `attention_fields/1` is called per attention item and answers the fields its source adds to the
  item's wire `attention` object.
  """

  @type request :: %{
          required(:organization_id) => binary(),
          required(:mission_id) => binary(),
          required(:now) => DateTime.t(),
          optional(:attention) => [map()]
        }

  @type level :: :list | :detail

  @doc "The fields to merge into each pass, by the pass row's `id`. A pass left out gets nothing."
  @callback decorate(request(), passes :: [map()], level()) :: %{optional(binary()) => map()}

  @doc "The fields to merge into the wire `attention` object of one attention item."
  @callback attention_fields(item :: map()) :: map()

  @optional_callbacks attention_fields: 1
end
