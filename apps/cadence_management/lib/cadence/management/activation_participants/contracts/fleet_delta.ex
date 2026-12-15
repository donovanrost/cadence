defmodule Cadence.Management.ActivationParticipants.Contracts.FleetDelta do
  @moduledoc """
  What a configuration apply (or its preview) would change in the running fleet, as the
  activation participants (`ActivationParticipant`) see it. Fleet builds it from the active fleet
  entries and the spacecraft records; a participant reads it and never reads the fleet itself.

  `mode` says what the caller wants of `assess/3`: `:preview` asks for HOLDs only, `:apply` for
  refusals only (the apply must not pay for the preview's reads).

  Each `Change` is one spacecraft the apply moves:
  - `spacecraft_id`, `display_name`, `scid`: the identity a hold names (Name + SCID);
  - `source_endpoint_ids`: its managed source endpoints, read once for the whole delta;
  - `before` / `after`: `%{catalog_revision_id, commanding_enabled, telemetry_enabled}` as the
    running entry has them and as the apply derives them (handled APIDs join with S7b);
  - `reasons`: `:catalog_changed | :commanding_off | :commanding_on | :telemetry_off |
    :telemetry_on`.
  """

  @type reason ::
          :catalog_changed | :commanding_off | :commanding_on | :telemetry_off | :telemetry_on
  @type change :: %{
          spacecraft_id: String.t(),
          display_name: String.t() | nil,
          scid: non_neg_integer() | nil,
          source_endpoint_ids: [String.t()],
          before: map(),
          after: map(),
          reasons: [reason()]
        }
  @type t :: %__MODULE__{mode: :preview | :apply, spacecraft: [change()]}

  defstruct mode: :preview, spacecraft: []

  @doc "The delta restricted to the changes that carry any of `reasons` (and only those reasons)."
  @spec only(t(), [reason()]) :: t()
  def only(%__MODULE__{} = delta, reasons) do
    spacecraft =
      for change <- delta.spacecraft,
          kept = Enum.filter(change.reasons, &(&1 in reasons)),
          kept != [],
          do: %{change | reasons: kept}

    %{delta | spacecraft: spacecraft}
  end

  @doc "The spacecraft changes that carry `reason`."
  @spec with_reason(t(), reason()) :: [change()]
  def with_reason(%__MODULE__{spacecraft: spacecraft}, reason),
    do: Enum.filter(spacecraft, &(reason in &1.reasons))

  @doc "A delta with the same changes, for the apply."
  @spec for_apply(t()) :: t()
  def for_apply(%__MODULE__{} = delta), do: %{delta | mode: :apply}
end
