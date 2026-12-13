defmodule Cadence.Platform.Architecture.ReadsWrites do
  @moduledoc """
  Detects Reads code that writes another layer's schema (ADR-025 section 5: Reads may use
  any plane's schemas for reads only).

  The compiled graph has no call-level information, so this is a proxy: the source is parsed
  and, inside **one function clause**, a candidate schema module is flagged when it is named
  together with a `Repo` write (`insert`, `update`, `delete`, their `!`/`_all` forms,
  `insert_or_update`) or any `Ecto.Multi` call. Names are resolved through the file's `alias`
  forms.

  A second proxy sees writes that go through a plane's functions rather than its schemas
  (`written_calls/2`, Z1r): a Reads clause that calls `Module.function(...)` on a plane or Platform
  module whose function name starts with a write verb (`@write_verbs`). `allowed_calls/0` is the
  explicit list of what is permitted (Platform audit events, DEC-ORCH-12.4, and the console action
  wrappers).
  Calls through `apply/3`, captures (`&Mod.fun/2`) and a module held in a variable are not seen.

  Known gap: a changeset or query built in one function and written in another is not seen,
  and a write whose target is only a variable is not tied to a schema. Writes to Reads' own
  tables are never flagged because only the candidates (foreign schemas) are tracked. Reads
  tests and review cover the gap; a data-flow analysis is not worth it for a rule with this
  few cases.
  """

  @writes ~w(insert insert! update update! delete delete! insert_all update_all delete_all
             insert_or_update insert_or_update!)a
  @defs [:def, :defp, :defmacro, :defmacrop]

  # A function whose name is a verb, or starts with `<verb>_`, writes (plane state or Platform
  # state); `replace` and `insert` also cover the store forms (`replace_value`, `insert_run`).
  # `resolve`, `put` and `mark` are left out on purpose: in this code base they name reads
  # (`resolve_request_bases`, `put_organization_id`) far more often than writes, so a Reads
  # `resolve` that writes is caught by the verb it calls (`acknowledge_*`, `update_*`).
  @write_verbs ~w(create update insert replace delete upsert acknowledge record publish enqueue
                  submit cancel retry persist remove abort approve reject decide discard)

  @doc """
  The calls Reads may make although their name is a write verb, as `{reads_module, module,
  function}` (`:any` for every Reads module). Every entry has a reason, and nothing else passes.

  Platform audit and Reads' own state (ADR-025 section 1, DEC-ORCH-12.4):
    * `LimitSelectedClockAudit` persists the selected-clock audit event through the Platform event
      store;
    * `MissionEvents.Projection` enqueues the rebuild job of Reads' own projection;
    * `MissionHealthSampler` reports metrics to the Platform observability reporter;
    * `ScopedReadUpdates.publish` tells open consoles to re-read (a notification, not state).

  Console action wrappers (DEC-Z1-S6-1, DEC-Z1-S7-2, DEC-Z1r-1): an attention source's
  `acknowledge`/`resolve`/`retry` is the console's action endpoint. The owning plane (or Platform)
  does the authorization, the write and the event; the Reads function builds the item from what
  it returns. They stay until the console composes the action itself (follow-up, Z1z).
  """
  @spec allowed_calls() :: [{String.t() | :any, String.t(), atom()}]
  def allowed_calls do
    [
      {"Cadence.Reads.Dashboards.LimitSelectedClockAudit", "Cadence.Platform.OperationalEvents",
       :persist_event},
      {"Cadence.Reads.MissionEvents.Projection", "Cadence.Platform.Jobs", :enqueue},
      {"Cadence.Reads.MissionHealthSampler", "Cadence.Platform.Observability", :record_metric},
      {:any, "Cadence.Platform.ScopedReadUpdates", :publish},
      {"Cadence.Reads.ContactStartAttention", "Cadence.Control.Contacts",
       :acknowledge_missed_contact_start},
      {"Cadence.Reads.ContactSettlementAttention", "Cadence.Control.Contacts",
       :acknowledge_lost_settlement},
      {"Cadence.Reads.ContactSettlementAttention", "Cadence.Control.Contacts",
       :retry_contact_settlement},
      {"Cadence.Reads.ScidMismatchAttention", "Cadence.Control.Contacts",
       :acknowledge_scid_mismatch},
      {"Cadence.Reads.PassResolutionAttention", "Cadence.Control.Contacts",
       :acknowledge_booking_conflict},
      {"Cadence.Reads.ExpiredGroupAttention", "Cadence.Control.CommandGroups",
       :acknowledge_expired},
      {"Cadence.Reads.ArchiveQuarantineAttention",
       "Cadence.Data.Protocol.RecordArchive.Quarantine", :retry_item},
      {"Cadence.Reads.ArchiveQuarantineAttention",
       "Cadence.Data.Protocol.RecordArchive.Quarantine", :discard_item},
      {"Cadence.Reads.JobOutcomeUnknownAttention", "Cadence.Platform.Jobs",
       :decide_outcome_unknown},
      {"Cadence.Reads.IngressBackpressureAttention", "Cadence.Data.Runtime.Ingress",
       :acknowledge_dropped_frames},
      {"Cadence.Reads.MissionModelApprovals", "Cadence.Management.MissionModels",
       :approve_revision}
    ]
  end

  @doc "The subset of `candidates` (module names) written in one clause of `source`."
  @spec written(String.t(), MapSet.t(String.t())) :: MapSet.t(String.t())
  def written(source, candidates) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        aliases = collect_aliases(ast)

        {_ast, found} =
          Macro.prewalk(ast, MapSet.new(), fn
            {kind, _meta, [_head, _body]} = clause, acc when kind in @defs ->
              {clause, MapSet.union(acc, clause_written(clause, aliases, candidates))}

            node, acc ->
              {node, acc}
          end)

        found

      {:error, _} ->
        MapSet.new()
    end
  end

  @doc """
  The `{module, function}` calls in `source` to a module of `candidates` (module names) whose
  function is a write verb and not in the allow-list, in call order, deduplicated.
  """
  @spec written_calls(String.t(), String.t(), MapSet.t(String.t())) :: [{String.t(), atom()}]
  def written_calls(source_module, source, candidates) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        aliases = collect_aliases(ast)

        {_ast, found} =
          Macro.prewalk(ast, [], fn
            {{:., _, [{:__aliases__, _, segments}, function]}, _, _args} = node, acc
            when is_atom(function) ->
              call = {resolve(segments, aliases), function}
              {node, if(flagged?(source_module, call, candidates), do: [call | acc], else: acc)}

            node, acc ->
              {node, acc}
          end)

        found |> Enum.reverse() |> Enum.uniq()

      {:error, _} ->
        []
    end
  end

  defp flagged?(source_module, {module, function}, candidates) do
    MapSet.member?(candidates, module) and write_function?(function) and
      not allowed?(source_module, module, function)
  end

  defp allowed?(source_module, module, function) do
    Enum.any?(allowed_calls(), fn {from, to, name} ->
      from in [:any, source_module] and to == module and name == function
    end)
  end

  defp write_function?(function) do
    name = function |> Atom.to_string() |> String.trim_trailing("!")
    Enum.any?(@write_verbs, &(name == &1 or String.starts_with?(name, &1 <> "_")))
  end

  defp clause_written(clause, aliases, candidates) do
    {_ast, {mentions, write?}} =
      Macro.prewalk(clause, {MapSet.new(), false}, fn
        {:__aliases__, _meta, segments} = node, {mentions, write?} ->
          {node, {MapSet.put(mentions, resolve(segments, aliases)), write?}}

        {{:., _, [{:__aliases__, _, segments}, function]}, _, _} = node, {mentions, write?} ->
          {node, {mentions, write? or write_call?(resolve(segments, aliases), function)}}

        node, acc ->
          {node, acc}
      end)

    if write?, do: MapSet.intersection(mentions, candidates), else: MapSet.new()
  end

  defp write_call?(module, function) do
    (String.ends_with?(module, "Repo") and function in @writes) or module == "Ecto.Multi"
  end

  defp collect_aliases(ast) do
    {_ast, aliases} =
      Macro.prewalk(ast, %{}, fn
        {:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, list}]} = node, acc ->
          added = for {:__aliases__, _, tail} <- list, into: %{}, do: {hd(tail), base ++ tail}
          {node, Map.merge(acc, added)}

        {:alias, _, [{:__aliases__, _, segments}, [as: {:__aliases__, _, [name]}]]} = node, acc ->
          {node, Map.put(acc, name, segments)}

        {:alias, _, [{:__aliases__, _, segments}]} = node, acc ->
          {node, Map.put(acc, List.last(segments), segments)}

        node, acc ->
          {node, acc}
      end)

    aliases
  end

  defp resolve([first | rest] = segments, aliases) do
    case Map.fetch(aliases, first) do
      {:ok, expanded} -> Enum.map_join(expanded ++ rest, ".", &to_string/1)
      :error -> Enum.map_join(segments, ".", &to_string/1)
    end
  end
end
