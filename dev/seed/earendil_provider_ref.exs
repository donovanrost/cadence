defmodule EarendilProviderRef do
  @moduledoc """
  The provider's name for a spacecraft, as the simulator spells it
  (`CadenceSimulator.Provider.configured_spacecraft_id/2`): its number is at least 3 digits wide and
  as wide as the largest number, so EARENDIL-001 up to 999 spacecraft and EARENDIL-0001 at 1,000.
  The seed's provider references and its simulator scenario must agree with the simulator, or the
  provider knows no spacecraft by the seed's names (BUG-R142-1: a 1,000-spacecraft reset left 999
  of them without an ephemeris upload, so no pass was ever offered).
  """

  @doc "The provider's name for spacecraft `index` of `count`."
  def name(index, count) do
    width = max(3, byte_size(Integer.to_string(count)))
    "EARENDIL-" <> String.pad_leading(Integer.to_string(index), width, "0")
  end
end
