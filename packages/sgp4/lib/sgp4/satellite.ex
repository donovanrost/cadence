defmodule Sgp4.Satellite do
  @moduledoc """
  An element set initialized for SGP4 or SDP4. The mean elements are in radians and rad/min
  (un-Kozai'd mean motion). The coefficients are computed once by `Sgp4.Init`.

  Build one with `Sgp4.init/1`; the fields are internal to the propagator.
  """

  @enforce_keys [:epoch, :jd_epoch, :gmst_epoch, :no, :ecco, :inclo, :isimp, :coefficients]
  defstruct [
    :epoch,
    :jd_epoch,
    :gmst_epoch,
    :no,
    :ecco,
    :inclo,
    :isimp,
    :coefficients,
    :deep_space
  ]

  # The coefficients, in the order `Sgp4.Propagator` matches them: one tuple, so a propagation
  # reads them in a single match.
  @coefficients [
    :nodeo,
    :argpo,
    :mo,
    :bstar,
    :mdot,
    :argpdot,
    :nodedot,
    :nodecf,
    :cc1,
    :cc4,
    :cc5,
    :t2cof,
    :omgcof,
    :xmcof,
    :eta,
    :delmo,
    :sinmao,
    :d2,
    :d3,
    :d4,
    :t3cof,
    :t4cof,
    :t5cof,
    :aycof,
    :xlcof,
    :con41,
    :x1mth2,
    :x7thm1,
    :sinio,
    :cosio
  ]

  @doc false
  def coefficient_names, do: @coefficients

  @type t :: %__MODULE__{}

  @doc "The orbital period in minutes, from the un-Kozai'd mean motion."
  @spec period_min(t()) :: float()
  def period_min(%__MODULE__{no: no}), do: 2.0 * :math.pi() / no
end
