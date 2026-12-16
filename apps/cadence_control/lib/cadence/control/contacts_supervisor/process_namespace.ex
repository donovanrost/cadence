defmodule Cadence.Control.ContactsSupervisor.ProcessNamespace do
  @moduledoc """
  Explicit process addresses owned by Contacts: the pass-results close-out.

  A root that names no close-out (roots built with `new!/1` in tests) does not run it, so two
  roots never claim the same name. The default value preserves Cadence's production name.
  """

  alias Cadence.Platform.ProcessNamespace, as: PlatformProcessNamespace

  defstruct pass_results_close_out: nil

  @type t :: %__MODULE__{pass_results_close_out: atom() | nil}

  @spec default() :: t()
  def default, do: %__MODULE__{pass_results_close_out: Cadence.Control.PassResultsCloseOut}

  @spec new!(keyword() | map()) :: t()
  def new!(attributes), do: PlatformProcessNamespace.new!(__MODULE__, attributes)
end
