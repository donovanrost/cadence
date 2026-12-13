defmodule CadenceWeb.Console.Capabilities do
  @moduledoc """
  The console's capability vocabulary for a scope, composed from each owning
  context's enforcing policy (DECISIONS #38): never a role table.

  - `command.request`, `command.approve`: commanding's review policy
    (`Cadence.Management.Commanding.capabilities/1`, the check
    `Management.Commanding.authorize/2` enforces).
  - `command.abort`: `GroupAbort.capabilities/1`, any mission operator (DECISIONS #42).
  - `org.invite`, `org.manage_members`: `Administration.organization_permissions/2`.
  - `dashboard.author`: `Cadence.Reads.Dashboards.Capabilities.list/1` (Policy `:author_dashboards`).

  The session's per-organization list also keeps the scope capabilities
  (`organization_admin`, `platform_admin`) it has always reported.
  """

  alias Cadence.Control.Commanding, as: ControlCommanding
  alias Cadence.Management.Commanding
  alias Cadence.Platform.Administration
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Reads.Dashboards.Capabilities, as: DashboardCapabilities

  @doc "Capabilities other contexts evaluate, for People members (`Administration.organization_people/3`)."
  @spec contributed(Scope.t()) :: [binary()]
  def contributed(%Scope{} = scope),
    do: Commanding.capabilities(scope) ++ ControlCommanding.abort_capabilities(scope)

  @doc "Everything `scope` holds in its organization, for the session."
  @spec organization(Scope.t()) :: [binary()]
  def organization(%Scope{organization_id: nil} = scope), do: scope_capabilities(scope)

  def organization(%Scope{organization_id: organization_id} = scope) do
    scope_capabilities(scope) ++
      contributed(scope) ++
      Administration.organization_permissions(scope, organization_id) ++
      DashboardCapabilities.list(scope)
  end

  defp scope_capabilities(scope),
    do: scope.capabilities |> Enum.map(&Atom.to_string/1) |> Enum.sort()
end
