defmodule Cadence.Workspace.Readiness.QueueSource do
  @moduledoc """
  Setup issues of the operator's queue (an attention source of the workspace area; ux U11): one
  **P3**, state `off` issue for each readiness finding of severity `blocker` or `not_set_up`
  (`Cadence.Workspace.Readiness.evaluate/2`, kept by `QueueCache`). The finding is the wire's `finding`; `count` is the number
  of things it affects. A finding names no single craft.

  The findings of every area arrive through one evaluation, so this stays one source; splitting
  them by owning area waits for per-area readiness.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Workspace.Readiness.QueueCache

  @source "setup"
  @setup_severities [:blocker, :not_set_up]

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def issues(%Query{} = query),
    do: build(QueueCache.findings(query.organization_id, query.mission_id))

  @doc "Pure: the setup issues of readiness `findings`."
  @spec build([map()]) :: [Issue.t()]
  def build(findings) do
    findings
    |> Enum.filter(&(&1.severity in @setup_severities))
    |> Enum.map(fn finding ->
      id = "setup:#{finding.id}"

      %Issue{
        source: @source,
        key: id,
        id: id,
        kind: :setup,
        priority: 3,
        state: :off,
        cause_key: id,
        count: finding.affected_count,
        fields: %{finding: finding}
      }
    end)
  end
end
