defmodule Cadence.Control.ActivationExecution.ExecutionView do
  @moduledoc """
  One activation execution in the console's words (ux U41): the sentences, the stuck rule and
  the retry rule that the L10 activation rows (`execution_view/2`) and the Now item
  (`Cadence.Reads.ActivationApplyAttention`, through `Cadence.Control.ActivationExecution`)
  both tell.
  """

  alias Cadence.Control.ActivationExecution.{Description, ExecutionLock, Resume}
  alias Cadence.Management.Activations, as: ManagementActivations
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Platform.JsonDocument

  @doc "Whether the execution failed, or stalled with no executor holding its lock."
  def stuck?(%{status: :failed}, _now), do: true

  def stuck?(%{status: :in_progress} = row, now),
    do: Resume.stalled?(row.started_at, now) and ExecutionLock.free?(row.activation_request_id)

  def stuck?(_row, _now), do: false

  @doc "When the execution became a problem: its failure, else its start."
  def since(%{status: :failed} = row), do: row.completed_at || row.started_at
  def since(row), do: row.started_at

  @doc """
  One execution in the console's words, for the L10 activation rows (api): `state`, `since`,
  `finished_at`, `error_code`, `error` (the same U41 sentence as the item) and `retryable`. A
  running execution only gets an error and `retryable: true` once it has stalled.

  `finished_at`: when it succeeded or failed; null while it runs (a resume clears it), so a held
  apply that resumes later reads its own finish time, not the decision's (ux #227).
  """
  @spec execution_view(map(), DateTime.t()) :: map()
  def execution_view(execution, now \\ DateTime.utc_now()) do
    error = unwrap(execution.error_document) || %{}
    code = if execution.status == :failed, do: error["code"]
    stalled? = execution.status == :in_progress and stuck?(execution, now)
    shown? = execution.status == :failed or stalled?
    ids = if shown?, do: describe(execution.activation_request_id).spacecraft_ids, else: []

    %{
      state: Atom.to_string(execution.status),
      since: since(execution),
      finished_at: execution.completed_at,
      error_code: code,
      error: if(shown?, do: error_sentence(execution.status, code, execution, ids)),
      retryable: stalled? or (execution.status == :failed and Resume.retryable_code?(code))
    }
  end

  @doc "What the approved request activates, for the execution's sentences."
  def describe(request_id) do
    case ManagementActivations.fetch_approved(request_id) do
      {:ok, approved} -> Description.describe(approved, ids: true)
      {:error, _not_approved} -> Description.describe(%{})
    end
  end

  @doc "The sentence for a failed or stalled execution (ux U41): never the raw reason."
  def error_sentence(:in_progress, _code, _row, _ids),
    do: "Applying didn't finish, and nothing is working on it now."

  def error_sentence(:failed, "activation_execution_interrupted", _row, _ids),
    do: "Applying was cut off: Cadence lost its database connection partway."

  def error_sentence(:failed, "spacecraft_configuration_review_stale", row, ids),
    do:
      "#{whose_configuration(row, ids)} changed after it was reviewed, so the reviewed version " <>
        "can't be applied."

  def error_sentence(:failed, "approved_activation_content_mismatch", _row, _ids),
    do: "What would be applied now differs from what was approved, so it wasn't applied."

  def error_sentence(:failed, "mission_model_revision_not_in_catalog", _row, _ids),
    do: "The catalog doesn't list the revision this request names, so it can't be applied."

  def error_sentence(:failed, _code, _row, _ids), do: "Applying failed."

  defp whose_configuration(row, [id]) do
    case SpacecraftStore.fetch_spacecraft(row.organization_id, row.mission_id, id) do
      {:ok, %{display_name: name}} when is_binary(name) -> "#{name}'s configuration"
      _unknown -> "A spacecraft's configuration"
    end
  end

  defp whose_configuration(_row, _several), do: "A spacecraft's configuration"

  defp unwrap(document), do: JsonDocument.unwrap_value(document)
end
