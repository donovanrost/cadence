defmodule Cadence.Models.MissionModels do
  @moduledoc """
  Management-plane persistence and lifecycle for immutable Mission Model layers,
  resolved revisions, diagnostics, and runtime plans.
  """

  import Ecto.Query

  alias Ecto.Multi

  alias Cadence.Catalog.MissionModel.{Compiler, CompilerResult, Layer, Revision, RuntimePlan}
  alias Cadence.Platform.Auth.Contracts.Scope

  alias Cadence.Models.MissionModels.Contracts.LockedRevision

  alias Cadence.Models.MissionModels.{
    Comparison,
    CompositionApproval,
    CompositionPin,
    CompositionProvenance,
    Compositions,
    CompositionViews,
    DiagnosticRow,
    LayerRow,
    RevisionLayerRow,
    RevisionRow,
    RuntimePlanRow,
    Selection
  }

  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @doc "Builds the exact revision and compiled-plan identity manifest for activation requests."
  def manifest(revision, plans) do
    %{
      "revision_id" => revision.revision_id,
      "content_sha256" => revision.content_sha256,
      "plans" =>
        Map.new(plans, fn {target, plan} ->
          {Atom.to_string(target),
           %{
             "plan_id" => plan.plan_id,
             "content_sha256" => plan.content_sha256,
             "target_contract_version" => plan.target_contract_version
           }}
        end)
    }
  end

  @doc "Reads only admitted command artifacts within the caller's active-generation transaction."
  defdelegate command_authoring_basis(organization_id, mission_id, manifest),
    to: Cadence.Models.MissionModels.CommandAuthoringBasis,
    as: :load

  @doc "Reads allowed enum values from the exact semantic revision used by a command."
  defdelegate command_argument_choices(organization_id, mission_id, revision_id, argument_ids),
    to: Cadence.Models.MissionModels.CommandArgumentChoices,
    as: :load

  @doc "Reads only the named declarations (stored JSON) from one revision."
  defdelegate declarations(organization_id, mission_id, revision_id, ids),
    to: Cadence.Models.MissionModels.DeclarationProjection,
    as: :load

  @spec compile_layers([Layer.t()], keyword()) ::
          {:ok, CompilerResult.t()} | {:error, term()}
  def compile_layers(layers, opts \\ []) when is_list(layers) and is_list(opts) do
    with {:ok, %CompilerResult{} = result} <- Compiler.compile(layers, opts),
         {:ok, result} <- keep_command_plan(result, Keyword.get(opts, :command_plan)),
         {:ok, _changes} <- persist_compilation(layers, result) do
      {:ok, result}
    end
  end

  # A revision at an authored head runs its base's command plan unchanged (P3 M2, #451; option B
  # agreed with commanding): the authored layer can't hold a command declaration, so its own
  # command plan differs from the base's only by the embedded revision id. That is checked, never
  # assumed: any other difference refuses the compile.
  defp keep_command_plan(result, nil), do: {:ok, result}

  defp keep_command_plan(
         %CompilerResult{plans: %{command: own} = plans} = result,
         %RuntimePlan{} = base
       ) do
    # The fresh plan is in memory (atom values), the base's as stored (JSON): compare both in the
    # stored form, the encoding persistence applies (commanding-eng's report on #1106).
    if without_revision(JsonDocument.encode(own.plan)) == without_revision(base.plan),
      do:
        {:ok,
         %{
           result
           | plans: %{
               plans
               | command: %{
                   base
                   | mission_model_revision_id: result.revision.revision_id,
                     mission_model_content_sha256: result.revision.content_sha256
                 }
             }
         }},
      else: {:error, :authored_head_changes_command_plan}
  end

  defp keep_command_plan(result, _base), do: {:ok, result}

  defp without_revision(%{} = map) when not is_struct(map),
    do:
      map
      |> Map.drop(["mission_model_revision_id", :mission_model_revision_id])
      |> Map.new(fn {k, v} -> {k, without_revision(v)} end)

  defp without_revision(list) when is_list(list), do: Enum.map(list, &without_revision/1)
  defp without_revision(value), do: value

  @doc """
  The mission composition that names `revision_id` (#542), or
  `{:error, :mission_model_revision_not_in_catalog}`: what approval and an activation's apply
  require of a revision (`CompositionApproval.require/3`).
  """
  @spec require_composition(binary(), binary(), binary()) ::
          {:ok, map()} | {:error, :mission_model_revision_not_in_catalog}
  defdelegate require_composition(organization_id, mission_id, revision_id),
    to: Cadence.Models.MissionModels.CompositionApproval,
    as: :require

  @spec compose(binary(), binary(), [binary()], keyword()) ::
          {:ok, CompilerResult.t()} | {:error, term()}
  def compose(organization_id, mission_id, layer_ids, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(layer_ids) do
    with {:ok, layers} <- fetch_layers_in_order(organization_id, mission_id, layer_ids) do
      compile_layers(layers, opts)
    end
  end

  @spec persist_layer(Layer.t()) :: {:ok, Layer.t()} | {:error, term()}
  def persist_layer(%Layer{} = layer) do
    case Repo.insert(LayerRow.changeset(layer), on_conflict: :nothing) do
      {:ok, _row} -> fetch_layer(layer.organization_id, layer.mission_id, layer.layer_id)
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch_layer(binary() | nil, binary(), binary()) :: {:ok, Layer.t()} | {:error, term()}
  def fetch_layer(organization_id, mission_id, layer_id)
      when is_binary(mission_id) and is_binary(layer_id) do
    LayerRow
    |> where([row], row.mission_id == ^mission_id and row.layer_id == ^layer_id)
    |> organization_filter(organization_id)
    |> Repo.one()
    |> case do
      nil -> {:error, :mission_model_layer_not_found}
      row -> {:ok, LayerRow.to_domain(row)}
    end
  end

  @doc """
  Holds `revision_ids` FOR SHARE until the caller's transaction ends, so a decision on one of them
  (`ModelRevisionDecisions`, FOR UPDATE) waits: an activation approval that just checked the model gate
  can't have it change before its record (director 11-17). Must run inside a transaction.
  """
  @spec share_lock_revisions(binary(), binary(), [binary()]) :: :ok
  def share_lock_revisions(_organization_id, _mission_id, []), do: :ok

  def share_lock_revisions(organization_id, mission_id, revision_ids) do
    RevisionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.revision_id in ^revision_ids
    )
    |> lock("FOR SHARE")
    |> select([row], row.revision_id)
    |> Repo.all()

    :ok
  end

  @doc """
  Runs `fun` inside a transaction with the revision row held FOR UPDATE: two decisions on one
  revision serialize (api-ops). `fun` gets the `LockedRevision` and returns
  `{:ok, locked | {:replayed, locked}}` (see `transition_revision/4`) or `{:error, reason}`, which
  rolls back; an unknown revision is `{:error, :mission_model_revision_not_found}`. The result is
  the revision (`{:replayed, revision}` for a replay).
  """
  @spec with_locked_revision(binary(), binary(), binary(), (LockedRevision.t() ->
                                                              {:ok, term()} | {:error, term()})) ::
          {:ok, Revision.t() | {:replayed, Revision.t()}} | {:error, term()}
  def with_locked_revision(organization_id, mission_id, revision_id, fun) do
    Repo.transaction(fn ->
      RevisionRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.revision_id == ^revision_id
      )
      |> lock("FOR UPDATE")
      |> Repo.one()
      |> decide_locked(fun)
    end)
    |> case do
      {:ok, {:replayed, %LockedRevision{revision: revision}}} -> {:ok, {:replayed, revision}}
      {:ok, %LockedRevision{revision: revision}} -> {:ok, revision}
      {:error, reason} -> {:error, reason}
    end
  end

  defp decide_locked(nil, _fun), do: Repo.rollback(:mission_model_revision_not_found)

  defp decide_locked(row, fun) do
    case fun.(locked_revision(row)) do
      {:ok, updated} -> updated
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp locked_revision(%RevisionRow{} = row) do
    %LockedRevision{
      organization_id: row.organization_id,
      mission_id: row.mission_id,
      revision_id: row.revision_id,
      status: row.status,
      approved_by: row.approved_by,
      approved_at: row.approved_at,
      content_sha256: row.content_sha256,
      revision: RevisionRow.to_domain(row),
      row: row
    }
  end

  @doc """
  Applies a decision's status change to a locked revision: `:approved` and `:rejected` record
  `actor` (the evidence document) at `at`; `:withdrawn` only flips the status (the decision itself
  is the append-only decision row the caller wrote in the same transaction).
  """
  @spec transition_revision(
          LockedRevision.t(),
          :approved | :rejected | :withdrawn,
          map(),
          DateTime.t()
        ) ::
          {:ok, LockedRevision.t()} | {:error, Ecto.Changeset.t()}
  def transition_revision(%LockedRevision{row: row}, status, actor, at) do
    row
    |> RevisionRow.status_changeset(status, actor, at)
    |> Repo.update()
    |> case do
      {:ok, updated} -> {:ok, locked_revision(updated)}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc "Whether the revision has its four runtime plans, all ready."
  @spec runtime_plans_ready?(binary(), binary(), binary()) :: boolean()
  def runtime_plans_ready?(organization_id, mission_id, revision_id) do
    statuses =
      RuntimePlanRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.revision_id == ^revision_id
      )
      |> select([row], row.status)
      |> Repo.all()

    length(statuses) == 4 and Enum.all?(statuses, &(&1 == "ready"))
  end

  @doc """
  A query of the ids among `revision_ids` whose status is withdrawn now, for a caller that joins
  or filters on it in its own single statement (`ModelRevisionDecisions.withdrawals/3`).
  """
  @spec withdrawn_revision_ids(binary(), binary(), [binary()]) :: Ecto.Query.t()
  def withdrawn_revision_ids(organization_id, mission_id, revision_ids) do
    from(revision in RevisionRow,
      where:
        revision.organization_id == ^organization_id and revision.mission_id == ^mission_id and
          revision.revision_id in ^revision_ids and revision.status == "withdrawn",
      select: revision.revision_id
    )
  end

  @doc """
  The model decisions people made in any of `mission_ids` (at or after `since` when given),
  newest first, for the organization audit, in one statement:
  `[%{mission_id, revision_id, decision: :approved | :rejected, at, by: %{"id", "display_name"}, evidence}]`.
  """
  # todo(authz): no scope here; callers authorize (the organization audit source).
  @spec list_model_decisions(binary(), [binary()], DateTime.t() | nil) :: [map()]
  def list_model_decisions(organization_id, mission_ids, since) do
    from(row in RevisionRow,
      where:
        row.organization_id == ^organization_id and row.mission_id in ^mission_ids and
          (not is_nil(row.approved_at) or not is_nil(row.rejected_at)),
      select:
        {row.mission_id, row.revision_id, row.status, row.approved_at, row.approved_by,
         row.rejected_at, row.rejected_by}
    )
    |> decided_since(since)
    |> Repo.all()
    |> Enum.flat_map(&decision/1)
    |> Enum.sort_by(& &1.at, {:desc, DateTime})
  end

  defp decided_since(query, nil), do: query

  defp decided_since(query, since),
    do: where(query, [row], row.approved_at >= ^since or row.rejected_at >= ^since)

  defp decision({mission, id, "rejected", _approved_at, _approved_by, at, by}),
    do: person(mission, id, :rejected, at, by)

  defp decision({mission, id, _status, at, by, _rejected_at, _rejected_by})
       when not is_nil(at),
       do: person(mission, id, :approved, at, by)

  defp decision(_row), do: []

  defp person(mission, id, decision, at, by) do
    case JsonDocument.unwrap_value(by) do
      %{"kind" => "user", "id" => user} = evidence ->
        [
          %{
            mission_id: mission,
            revision_id: id,
            decision: decision,
            at: at,
            by: %{"id" => user, "display_name" => evidence["display_name"]},
            evidence: evidence
          }
        ]

      _not_a_person ->
        []
    end
  end

  @spec fetch_revision(binary() | nil, binary(), binary()) ::
          {:ok, Revision.t()} | {:error, term()}
  def fetch_revision(organization_id, mission_id, revision_id)
      when is_binary(mission_id) and is_binary(revision_id) do
    RevisionRow
    |> where([row], row.mission_id == ^mission_id and row.revision_id == ^revision_id)
    |> organization_filter(organization_id)
    |> Repo.one()
    |> case do
      nil -> {:error, :mission_model_revision_not_found}
      row -> {:ok, RevisionRow.to_domain(row)}
    end
  end

  @spec list_revisions(binary() | nil, binary(), keyword()) :: [Revision.t()]
  def list_revisions(organization_id, mission_id, opts \\ []) when is_binary(mission_id) do
    RevisionRow
    |> where([row], row.mission_id == ^mission_id)
    |> organization_filter(organization_id)
    |> status_filter(Keyword.get(opts, :status))
    |> order_by([row], desc: row.inserted_at, desc: row.revision_id)
    |> Repo.all()
    |> Enum.map(&RevisionRow.to_domain/1)
  end

  @doc "The status of each of `revision_ids` (one query, no documents decoded): `%{id => status}`."
  @spec revision_statuses(binary(), binary(), [binary()]) :: %{binary() => atom()}
  def revision_statuses(_organization_id, _mission_id, []), do: %{}

  def revision_statuses(organization_id, mission_id, revision_ids) do
    RevisionRow
    |> where([row], row.mission_id == ^mission_id and row.revision_id in ^revision_ids)
    |> organization_filter(organization_id)
    |> select([row], {row.revision_id, row.status})
    |> Repo.all()
    |> Map.new(fn {id, status} -> {id, String.to_existing_atom(status)} end)
  end

  @doc """
  The status each of `revision_ids` has for running it: its stored status, or for a revision at
  an authored head, the status derived from its composition's base and the head (P3 M1, #451;
  `MissionModels.EffectiveStatuses`). The model gate and every reader that decides whether a
  revision may run use this, never `revision_statuses/3` alone.
  """
  @spec effective_statuses(binary(), binary(), [binary()]) :: %{binary() => atom()}
  defdelegate effective_statuses(organization_id, mission_id, revision_ids),
    to: Cadence.Models.MissionModels.EffectiveStatuses,
    as: :statuses

  @doc """
  The revision whose approval each of `revision_ids` carries (P3 M1, #451): a revision at an
  authored head maps to its base, any other to itself. For withdrawal reads (E2): a withdrawn
  base reaches every craft running a head built on it.
  """
  @spec approval_bases(binary(), binary(), [binary()]) :: %{binary() => binary() | nil}
  defdelegate approval_bases(organization_id, mission_id, revision_ids),
    to: Cadence.Models.MissionModels.EffectiveStatuses

  @doc "The authored head each of `revision_ids` is linked at, nil for a base (P3 M2, #451)."
  @spec authored_heads(binary(), binary(), [binary()]) :: %{binary() => binary() | nil}
  defdelegate authored_heads(organization_id, mission_id, revision_ids),
    to: Cadence.Models.MissionModels.EffectiveStatuses

  @spec fetch_plan(binary() | nil, binary(), binary(), atom()) ::
          {:ok, RuntimePlan.t()} | {:error, term()}
  def fetch_plan(organization_id, mission_id, revision_id, target)
      when is_binary(mission_id) and is_binary(revision_id) and is_atom(target) do
    RuntimePlanRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.revision_id == ^revision_id and
        row.target == ^Atom.to_string(target)
    )
    |> organization_filter(organization_id)
    |> Repo.one()
    |> case do
      nil -> {:error, :mission_model_runtime_plan_not_found}
      row -> {:ok, RuntimePlanRow.to_domain(row)}
    end
  end

  @doc """
  The monitoring plan of each of `revision_ids` in one statement: `%{revision_id => RuntimePlan}`
  (a revision with none is left out). A revision's plan never changes.
  """
  @spec fetch_monitoring_plans(binary() | nil, binary(), [binary()]) :: %{
          binary() => RuntimePlan.t()
        }
  def fetch_monitoring_plans(_organization_id, _mission_id, []), do: %{}

  def fetch_monitoring_plans(organization_id, mission_id, revision_ids)
      when is_binary(mission_id) do
    RuntimePlanRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.revision_id in ^revision_ids and
        row.target == "monitoring"
    )
    |> organization_filter(organization_id)
    |> Repo.all()
    |> Map.new(&{&1.revision_id, RuntimePlanRow.to_domain(&1)})
  end

  @spec fetch_runtime_plans(binary() | nil, binary(), binary()) ::
          {:ok, %{required(atom()) => RuntimePlan.t()}} | {:error, term()}
  def fetch_runtime_plans(organization_id, mission_id, revision_id)
      when is_binary(mission_id) and is_binary(revision_id) do
    targets = [:telemetry, :algorithm, :monitoring, :command]
    names = Enum.map(targets, &Atom.to_string/1)

    # One read for the four plans (a request loads the basis several times). The error is still the
    # first missing target in this order.
    found =
      RuntimePlanRow
      |> where(
        [row],
        row.mission_id == ^mission_id and row.revision_id == ^revision_id and
          row.target in ^names
      )
      |> organization_filter(organization_id)
      |> Repo.all()
      |> Map.new(&{&1.target, &1})

    Enum.reduce_while(targets, {:ok, %{}}, fn target, {:ok, plans} ->
      case Map.fetch(found, Atom.to_string(target)) do
        {:ok, row} -> {:cont, {:ok, Map.put(plans, target, RuntimePlanRow.to_domain(row))}}
        :error -> {:halt, {:error, {target, :mission_model_runtime_plan_not_found}}}
      end
    end)
  end

  @doc "Registers an approved, mission-scoped replay case for high-risk comparisons."
  def register_qualification_case(%Scope{} = current_scope, mission_id, name, updates, opts \\ []) do
    Comparison.register_case(current_scope, mission_id, name, updates, opts)
  end

  @typedoc "What the console shows of the composition behind a model revision."
  @type composition_view :: CompositionViews.t()

  @doc "A composition's loaded view per revision id, in a fixed number of queries."
  @spec composition_views(binary(), binary(), [binary() | nil]) :: %{
          binary() => composition_view()
        }
  def composition_views(organization_id, mission_id, revision_ids),
    do: CompositionViews.for_revisions(organization_id, mission_id, revision_ids)

  @doc "The composition id behind each revision id (revisions with none are absent)."
  @spec composition_ids(binary(), binary(), [binary() | nil]) :: %{binary() => binary()}
  def composition_ids(organization_id, mission_id, revision_ids),
    do: CompositionViews.ids_for_revisions(organization_id, mission_id, revision_ids)

  @doc "The composition a revision was resolved from."
  @spec composition_of_revision(binary(), binary(), binary()) ::
          {:ok, Compositions.t()} | {:error, :not_found}
  def composition_of_revision(organization_id, mission_id, revision_id),
    do: Compositions.for_revision(organization_id, mission_id, revision_id)

  @doc "The revision a composition resolves to under an authored head (see `Compositions`)."
  @spec effective_composition_revision(binary(), binary(), binary(), binary() | nil, keyword()) ::
          {:ok, binary()} | {:error, term()}
  def effective_composition_revision(
        organization_id,
        mission_id,
        composition_id,
        authored_head,
        opts \\ []
      ),
      do:
        Compositions.effective_revision(
          organization_id,
          mission_id,
          composition_id,
          authored_head,
          opts
        )

  @doc "Checks an authored layer against the composition it would mount on."
  @spec check_composition_at(binary(), binary(), binary(), Layer.t()) ::
          {:ok, [map()]} | {:error, term()}
  def check_composition_at(organization_id, mission_id, composition_id, %Layer{} = authored),
    do: Compositions.check_at(organization_id, mission_id, composition_id, authored)

  @doc "The composition's per-mission short number, or nil."
  @spec composition_number(binary(), binary(), binary()) :: pos_integer() | nil
  def composition_number(organization_id, mission_id, composition_id),
    do: CompositionProvenance.number(organization_id, mission_id, composition_id)

  @doc """
  The staged pin `{catalog_revision_id, composition_id}` for a document pinning `composition`
  (`CompositionPin.derive/4`): the spacecraft profile and override kinds derive it at staging.
  """
  @spec derive_composition_pin(binary(), binary(), binary() | nil, binary() | nil) ::
          {:ok, CompositionPin.pin()} | {:error, [map()]}
  def derive_composition_pin(organization_id, mission_id, composition, given),
    do: CompositionPin.derive(organization_id, mission_id, composition, given)

  @doc """
  Field errors for a composition pin that changed (`CompositionPin.errors/5`), at preview and again
  at apply.
  """
  @spec composition_pin_errors(
          binary(),
          binary(),
          CompositionPin.pin(),
          CompositionPin.pin(),
          binary()
        ) :: [map()]
  def composition_pin_errors(organization_id, mission_id, previous, pin, path),
    do: CompositionPin.errors(organization_id, mission_id, previous, pin, path)

  @doc """
  Every actor separation counts for approving `revision_id`: the union of its composition's
  layers' importers and its composer (`CompositionApproval.importer_actors/3`).
  """
  @spec importer_actors(binary(), binary(), binary()) :: [
          {:user, binary()} | {:service, binary()}
        ]
  def importer_actors(organization_id, mission_id, revision_id),
    do: CompositionApproval.importer_actors(organization_id, mission_id, revision_id)

  @doc "What an approval records about the composition it approved: its id and each layer's digest."
  @spec composition_evidence(Compositions.t()) :: map()
  def composition_evidence(composition), do: CompositionApproval.evidence(composition)

  @doc "The imported layers of a composition with the people who imported each."
  @spec layer_importers(binary(), binary(), Compositions.t() | map()) :: [{binary(), [map()]}]
  def layer_importers(organization_id, mission_id, composition),
    do: CompositionApproval.layer_importers(organization_id, mission_id, composition)

  @doc """
  The composition that names `revision_id`, when every imported layer comes from a catalog-named
  import; otherwise the not-named refusal.
  """
  @spec require_named_composition(binary(), binary(), binary()) ::
          {:ok, Compositions.t()} | {:error, :mission_model_revision_not_in_catalog}
  def require_named_composition(organization_id, mission_id, revision_id),
    do: CompositionApproval.require(organization_id, mission_id, revision_id)

  @doc "The revision a composition's pin selects, or why none is selectable."
  @spec select_revision(binary(), binary(), binary(), keyword()) ::
          {:ok, binary()} | {:error, :not_approved | :reapproval_needed | :withdrawn}
  def select_revision(organization_id, mission_id, composition_id, opts \\ []),
    do: Selection.select(organization_id, mission_id, composition_id, opts)

  @doc "A composition's linked revisions in selection order, with status and runnability."
  @spec ranked_revisions(binary(), binary(), binary(), keyword()) :: [
          %{
            revision_id: binary(),
            compiler_version: binary(),
            linked_at: DateTime.t(),
            status: binary(),
            runnable: boolean()
          }
        ]
  def ranked_revisions(organization_id, mission_id, composition_id, opts \\ []),
    do: Selection.ranked(organization_id, mission_id, composition_id, opts)

  @doc "Runs a comparison report of a candidate revision against its baseline."
  @spec run_comparison(
          binary(),
          binary(),
          binary(),
          binary() | nil,
          pos_integer() | nil,
          keyword()
        ) :: {:ok, map()} | {:error, term()}
  def run_comparison(
        organization_id,
        mission_id,
        candidate_revision_id,
        binding_set_id,
        binding_set_version,
        opts
      ),
      do:
        Comparison.run(
          organization_id,
          mission_id,
          candidate_revision_id,
          binding_set_id,
          binding_set_version,
          opts
        )

  @doc "A stored comparison report."
  @spec fetch_comparison(binary(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def fetch_comparison(organization_id, mission_id, comparison_report_id),
    do: Comparison.fetch(organization_id, mission_id, comparison_report_id)

  defp persist_compilation(layers, %CompilerResult{} = result) do
    multi =
      Enum.reduce(layers, Multi.new(), fn layer, acc ->
        Multi.insert(acc, {:mission_model_layer, layer.layer_id}, LayerRow.changeset(layer),
          on_conflict: :nothing
        )
      end)
      |> Multi.insert(:mission_model_revision, RevisionRow.changeset(result.revision),
        on_conflict: :nothing
      )
      |> add_revision_layers(result.revision)
      |> add_revision_diagnostics(result.revision)
      |> add_runtime_plans(result)

    Repo.transaction(multi)
  end

  defp add_revision_layers(multi, revision) do
    revision.layer_ids
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {layer_id, position}, acc ->
      Multi.insert(
        acc,
        {:mission_model_revision_layer, position},
        RevisionLayerRow.changeset(revision.revision_id, layer_id, position),
        on_conflict: :nothing
      )
    end)
  end

  defp add_revision_diagnostics(multi, revision) do
    revision.diagnostics
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {diagnostic, index}, acc ->
      changeset = DiagnosticRow.changeset(revision, diagnostic)

      Multi.insert(acc, {:mission_model_diagnostic, index}, changeset, on_conflict: :nothing)
    end)
  end

  defp add_runtime_plans(multi, %CompilerResult{} = result) do
    Enum.reduce(result.plans, multi, fn {target, plan}, acc ->
      acc
      |> Multi.insert(
        {:mission_model_runtime_plan, target},
        RuntimePlanRow.changeset(result.revision, plan),
        on_conflict: :nothing
      )
      |> add_plan_diagnostics(result.revision, plan)
    end)
  end

  defp add_plan_diagnostics(multi, revision, plan) do
    plan.diagnostics
    |> Enum.filter(&(&1.target == plan.target))
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {diagnostic, index}, acc ->
      changeset = DiagnosticRow.changeset(revision, diagnostic, plan_id: plan.plan_id)

      Multi.insert(
        acc,
        {:mission_model_plan_diagnostic, plan.target, index},
        changeset,
        on_conflict: :nothing
      )
    end)
  end

  defp fetch_layers_in_order(organization_id, mission_id, layer_ids) do
    layer_ids
    |> Enum.reduce_while({:ok, []}, fn layer_id, {:ok, acc} ->
      case fetch_layer(organization_id, mission_id, layer_id) do
        {:ok, layer} -> {:cont, {:ok, [layer | acc]}}
        {:error, reason} -> {:halt, {:error, {layer_id, reason}}}
      end
    end)
    |> case do
      {:ok, layers} -> {:ok, Enum.reverse(layers)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp organization_filter(query, nil), do: where(query, [row], is_nil(row.organization_id))

  defp organization_filter(query, organization_id),
    do: where(query, [row], row.organization_id == ^organization_id)

  defp status_filter(query, nil), do: query

  defp status_filter(query, status),
    do: where(query, [row], row.status == ^Atom.to_string(status))
end
