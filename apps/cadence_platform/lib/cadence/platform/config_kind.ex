defmodule Cadence.Platform.ConfigKind do
  @moduledoc """
  Contract between mission change sets and one kind of governed setup entity.

  A kind translates its entity to and from a canonical **document**: a JSON-safe map with string
  keys. Change sets stage edits against documents, diff them, detect conflicts by value and keep
  before/after documents in the revision ledger. The kind owns validation and persistence.

  ## Side-effect rule

  `validate/6` and `write/7` run inside a database transaction. During a preview that transaction
  is rolled back, so they must only read and write through `Cadence.Platform.Repo`. They must not
  broadcast, call processes, spawn tasks or emit telemetry. Everything observable outside the
  database happens in the change set's after-commit tail, driven by `runtime_impact/3`.

  Kinds are listed by the activation participants (`Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant`),
  each with a phase (`:entity | :derived | :holds`).
  """

  @type document :: %{optional(String.t()) => term()}
  @type action :: :create | :update | :delete
  @type field_error :: %{path: String.t(), message: String.t()}
  @type entry :: %{
          kind: String.t(),
          entity_id: String.t(),
          op: action(),
          previous: document() | nil,
          proposed: document() | nil
        }

  @doc "Stable kind key, e.g. `\"ground_station\"`."
  @callback kind() :: String.t()

  @doc "Prefix used when the change set mints an id for a created entity."
  @callback id_prefix() :: String.t()

  @doc "Current documents for the given ids. Missing or archived entities are absent from the map."
  @callback load(organization_id :: String.t(), mission_id :: String.t(), [String.t()]) ::
              %{String.t() => document()}

  @doc """
  The display name of each live entity among the given ids, for the lines of a preview or an
  entry (`%{id => name}`). A kind with wide documents implements it to read the name alone;
  without it the name is the loaded document's `display_name`.
  """
  @callback names(organization_id :: String.t(), mission_id :: String.t(), [String.t()]) ::
              %{String.t() => String.t()}

  @doc """
  Shape and field validation of a proposed document, without cross-entity checks.
  Used when staging. Returns the normalized document.
  """
  @callback normalize(action(), entity_id :: String.t(), document() | nil) ::
              {:ok, document() | nil} | {:error, [field_error()]}

  @doc "Full validation of a transition against the current database state (references, uniqueness)."
  @callback validate(
              organization_id :: String.t(),
              mission_id :: String.t(),
              action(),
              entity_id :: String.t(),
              previous :: document() | nil,
              proposed :: document() | nil
            ) :: :ok | {:error, [field_error()]}

  @doc """
  Persists the transition. Returns the stored document plus any further entity changes the write
  caused (for example spacecraft moved to a new profile version), so they enter the ledger too.
  """
  @callback write(
              organization_id :: String.t(),
              mission_id :: String.t(),
              action(),
              entity_id :: String.t(),
              previous :: document() | nil,
              proposed :: document() | nil,
              options :: map()
            ) :: {:ok, document() | nil, [entry()]} | {:error, term()}

  @doc """
  The console's edit form for this kind: field maps built with `Cadence.Platform.ConfigFields.schema_field/4`
  (`path, label, type, unit, enum, range, default, required, help, visible_when`, and optionally
  `section`, `create_only`, `pattern`). The tenant is passed because some choices come from it
  (providers, profiles, stations). A kind without a form doesn't implement it.
  """
  @callback schema(organization_id :: String.t(), mission_id :: String.t()) :: {:ok, [map()]}

  @doc """
  The kind's own wording of a change: `fields` are an item's changed paths already labelled from the
  schema (`label`, `unit`); return them with whatever the kind adds (`before_label`, `after_label`,
  `note`). `item` is the preview item or revision entry.
  """
  @callback label(item :: map(), fields :: [map()]) :: [map()]

  @doc "One-line human summary of the change."
  @callback summary(action(), previous :: document() | nil, proposed :: document() | nil) ::
              String.t()

  @doc """
  What the after-commit tail must notify: `:none`, `:generation`, or a key an activation
  participant reacts to in its `after_activation/3` (`:contacts` today). The vocabulary is open.
  """
  @callback runtime_impact(action(), previous :: document() | nil, proposed :: document() | nil) ::
              atom()

  @doc "Per-spacecraft effect of the change, for previews (`changes N · keeps M`)."
  @callback effect(
              organization_id :: String.t(),
              mission_id :: String.t(),
              action(),
              entity_id :: String.t(),
              previous :: document() | nil,
              proposed :: document() | nil,
              options :: map()
            ) :: %{changes: non_neg_integer(), keeps: [map()]} | nil

  @doc """
  Validates op options that are not part of the document (e.g. a profile edit's rollout).
  Kinds without options don't implement it, and staging refuses options for them.
  """
  @callback normalize_options(action(), map()) :: {:ok, map()} | {:error, [field_error()]}

  @doc """
  Runs once after every op of a run has been written, in the same transaction. A kind that
  derives state from other kinds (for example routes from profiles, pins and overrides) brings
  it in line here and returns the changes as ledger entries, plus what the after-commit tail
  must notify. Field errors make the run a NO-GO.
  """
  @callback finalize(organization_id :: String.t(), mission_id :: String.t(), [entry()]) ::
              {:ok, [entry()], [atom()]} | {:error, [field_error()]}

  @doc """
  Compatibility HOLDs for a run, after finalize: things that will apply but deserve an explicit
  acknowledgement (e.g. framing that will change decode). Read-only.
  """
  @callback holds(organization_id :: String.t(), mission_id :: String.t(), [entry()]) :: [map()]

  @doc """
  Runs after the change set has committed, with this kind's entries of the applied run: the
  place to announce what changed outside the database (e.g. limit facts), since `write/7` and
  `finalize/3` run inside the transaction (and a preview rolls it back). Never runs for a
  preview. A failure leaves the revision applied and the runtime reported degraded.
  """
  @callback after_commit(organization_id :: String.t(), mission_id :: String.t(), [entry()]) ::
              :ok

  @doc """
  The entity id a create gets, when the kind's ids follow from the document (a limit
  definition's is its point and limit set's). Without it, creates get a fresh `id_prefix/0` id.
  When that id is live already, staging calls `validate/6` with the live document as `previous`
  so the kind words the refusal.
  """
  @callback create_entity_id(document()) :: String.t()

  @doc """
  Refuses an update or delete at STAGE (nothing staged) with a reason the API carries as is, e.g.
  `{:in_use, uses}`. `deleting` is what this stage and the open set delete beside it, as
  `{kind, entity_id}`. The same rule belongs in validate/6 too, which re-runs at preview and apply.
  """
  @callback stage_check(
              String.t(),
              String.t(),
              :update | :delete,
              String.t(),
              deleting :: MapSet.t({String.t(), String.t()})
            ) :: :ok | {:error, term()}

  @doc """
  `stage_check/5` for every update and delete of one stage request, asked once: `edits` is
  `{action, entity_id}` for each, and the answer is `%{entity_id => :ok | {:error, term()}}` (an id
  left out passes). A kind with it is not asked `stage_check/5` for these ops.
  """
  @callback stage_checks(
              String.t(),
              String.t(),
              edits :: [{:update | :delete, String.t()}],
              deleting :: MapSet.t({String.t(), String.t()})
            ) :: %{String.t() => :ok | {:error, term()}}

  @doc """
  Why an entity this kind doesn't load (nothing current) can't be changed, as field errors:
  staging refuses an update or delete of it with these instead of "This no longer exists".
  """
  @callback absent_errors(organization_id :: String.t(), mission_id :: String.t(), String.t()) ::
              [field_error()]

  @doc """
  Refuses ops of this STAGE request against what the change set already has staged, under the
  set lock (nothing is staged on a refusal): e.g. a SCID another spacecraft's staged op holds
  (S9). `staged` is the set's staged ops after this author's overlapping ones are replaced;
  `prepared` is the request's ops in order, so the error's index is the request's. A kind sees
  every op and picks its own.
  """
  @callback stage_conflicts(
              organization_id :: String.t(),
              mission_id :: String.t(),
              staged :: [map()],
              prepared :: [map()]
            ) :: :ok | {:error, {:invalid_op, non_neg_integer(), [field_error()]}}

  @doc """
  Rewrites a staged document before `normalize/3`, with the tenant in hand, AT STAGING ONLY (never
  at apply): e.g. D3 derives a profile's `catalog_revision_id` from the composition it pins
  (#544). `previous` is the live document (nil for a create), `touched` the paths the op
  sets. Paths it changes beyond `touched` are staged as further changes, so the staged op names
  exactly what apply will write.
  """
  @callback translate(
              String.t(),
              String.t(),
              previous :: document() | nil,
              proposed :: document(),
              touched :: [String.t()]
            ) :: {:ok, document()} | {:error, [field_error()]}

  @doc """
  Optionally runs a consecutive group of distinct entities together. Earlier operations are
  already visible in the transaction. The pipeline still checks bases and records revisions.
  """
  @callback load_batch(String.t(), String.t(), [String.t()]) :: {map(), term()}

  @doc """
  `load_batch/3` for the first run of the kind, from what `prepare_run/3` answered (`{:ok,
  prepared}`): the entities it already read under its locks, so the run does not read them again.
  `prepared` may cover more ids than the run's; the answer is what `load_batch/3` would give.
  Called only when `prepare_run/3` answered `{:ok, prepared}` and nothing has run since.
  """
  @callback load_batch(String.t(), String.t(), [String.t()], term()) :: {map(), term()}

  @doc """
  Validates and writes the batch. Return one outcome per transition, in order, including
  `{:invalid, fields}` for every transition that `validate/6` would reject. The pipeline delegates
  validation to this callback and runs kinds that export `effect/7` through the single-op path.

  The reads (references, current rows) are made once for the batch and the writes are bulk
  statements, so the cost does not grow with the number of ops. A transition the store refuses is
  `{:error, reason}`: the run stops there, as `write/7` returning `{:error, reason}` does, and the
  outcomes after it are not looked at. Validate and write exactly what `validate/6` and `write/7`
  would, op by op in order: an op sees what the ones before it in the batch wrote.
  """
  @callback write_batch(String.t(), String.t(), [map()], term()) ::
              {:ok, [{:ok, document() | nil} | {:invalid, [field_error()]} | {:error, term()}]}
              | {:error, String.t(), term()}
              | {:error, term()}
  @callback batchable?(map()) :: boolean()

  @doc """
  `effect/7` for a batched run (QA-13401): the effects of every transition of the run, asked once
  and before `write_batch/4` writes them (an effect describes the change from the state it is made
  against). The answer is `%{entity_id => effect}`; a transition with none is left out. A kind that
  exports `effect/7` runs one op at a time unless it also exports this callback, in which case it
  runs in batches and `effect/7` is not called for the run's ops. `context` is the one
  `load_batch/3` returned.
  """
  @callback effect_batch(String.t(), String.t(), [map()], term()) :: %{String.t() => map()}

  @doc """
  Called once by a run before its first op, with every op of the kind (`ops`, as the pipeline gets
  them), for the locks a batched kind must take in one fixed order across all of its runs (QA-13401:
  the listen ports of every transport op of the set), so two sets that overlap cannot take them in
  opposite orders and deadlock. It runs inside the run's transaction and writes nothing.

  A kind that reads its entities to find what to lock answers `{:ok, prepared}` and takes them
  again in `load_batch/4` (only the first run, and only before any step has run).
  """
  @callback prepare_run(String.t(), String.t(), [map()]) :: :ok | {:ok, term()}

  @doc """
  The change-set lane the kind's changes stage in (ADR-020 P3, #451; U108): `:configuration`
  (the default, every kind before P3) or `:monitoring`. Every kind is in exactly one lane, so two
  lanes never stage the same entity.
  """
  @callback lane() :: :configuration | :monitoring

  @optional_callbacks lane: 0,
                      schema: 2,
                      label: 2,
                      stage_check: 5,
                      stage_checks: 4,
                      stage_conflicts: 4,
                      translate: 5,
                      absent_errors: 3,
                      effect: 7,
                      normalize_options: 2,
                      finalize: 3,
                      holds: 3,
                      after_commit: 3,
                      create_entity_id: 1,
                      load_batch: 3,
                      load_batch: 4,
                      write_batch: 4,
                      batchable?: 1,
                      effect_batch: 4,
                      prepare_run: 3,
                      names: 3
end
