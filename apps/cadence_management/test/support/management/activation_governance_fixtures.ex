# planes:home management
defmodule Cadence.ActivationGovernanceFixtures do
  @moduledoc """
  Test control of the deployment's activation governance, a Management setting
  (`config :cadence_management, :activation_governance`), which is why it lives outside the Platform support.
  """

  @doc "Sets the deployment default approval requirement for the duration of a test."
  def with_approval_required(required?) do
    previous = Application.get_env(:cadence_management, :activation_governance, [])
    Application.put_env(:cadence_management, :activation_governance, approval_required: required?)
    fn -> Application.put_env(:cadence_management, :activation_governance, previous) end
  end
end
