defmodule Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant do
  @moduledoc """
  What an area contributes to a mission configuration apply (ADR-026 S1). Fleet owns the change-set
  engine and the activation; every other area that has something to say about it (commanding
  holds and cancels, contacts re-plan, ground network kinds, telemetry kinds and decom) implements
  this behaviour in its own feature, and the composition lists the implementations. Fleet's
  engine and kinds call the registry (`Cadence.Management.ActivationParticipants`) and name
  none of them.

  Inversion (DEC-SP-4): config :cadence_management, :activation_participants

  The list order is the registration order. It decides the order of holds, refusals, `on_apply`
  and `after_activation` calls and, within a phase, of kinds.

  Only `key/0` and `config_kinds/0` are required; the registry calls an optional callback only
  when the module exports it.

  ## Callbacks

    * `config_kinds/0`: the `Cadence.Platform.ConfigKind` modules the area contributes, each with a
      phase. A stable sort by phase (`:entity` < `:derived` < `:holds`) replaces order by position in
      one global list: `finalize/3` and `holds/3` run in that order.
    * `assess/3`: read-only. `%{holds, refusals}`; the delta's `mode` says which one is wanted
      (`:preview` HOLDs, `:apply` refusals as the `{:error, reason}` terms the apply returns).
    * `on_apply/5`: work inside the apply transaction (`Repo` only, no broadcast or process call,
      as for `ConfigKind.write/7`). `{:ok, output}` is kept under the participant's key in the
      apply's `outputs`, and `after_activation/3` sees it.
    * `after_activation/3`: after the apply committed (or an activation executed). Never part of
      the transaction. An error marks the runtime degraded (change set) or fails the execution.
    * `uses/4`: "is this still used?": `%{id => %{use_key => value}}` for a subject
      `{:transport | :ground_station | :spacecraft | :scid, [id]}`. Options: `except:` (what the
      same stage deletes beside it) and `want:` (the use keys asked for, so a caller that needs
      one read does not pay for the other). Subjects also include `{:revision, [revision_id]}`.
    * `review_contribution/3`: what the area adds to a spacecraft's configuration review, as a
      contribution with `capability_instances` and `rules` (telemetry's decommutation binding
      rules). The review merges the contributions in registration order and a refusal stops it.

  ## Deviations from the ADR's callback list, and why

    * `on_apply` takes a **stage** first. The apply does participant work at two points of the
      transaction: telemetry's packet-input resync inside `derive_configurations`
      (`:configurations_compiled`, before the assignment rows are appended) and commanding's
      cancellation after the binding set is built and before the activation is recorded
      (`:before_activation`). One undifferentiated hook would move one of them relative to the
      writes around it.
    * `after_activation` is called at **three stages** through `applied.stage`: `:committed` and
      `:announced` (the change set's after-commit tail, before the runtime converges, either side of
      the kinds' `after_commit/3`) and `:converged` (after the runtime applied the generation, in
      both apply paths). They keep today's order of effects exactly: the contacts kick happens
      before the kinds' announcements, the commanding settle after them, and the decom hook only
      once the runtime is applied.
    * `assess` carries a **mode** in the delta: the preview HOLD reads waiting and in-flight
      commands, the apply's race guard reads in-flight only, and one read of both in the apply
      would add a query inside the transaction.
    * `uses` returns a **map keyed by use kind**, not a list of `%{kind, count, items}`: its
      consumers read different shapes per use (`%{count, items}`, `%{count, next_at}`, a boolean per
      spacecraft) and the console decodes the in-use refusal as it is today. For a transport or a
      ground station the registry guarantees the five keys (`routes`, `profile_routes`,
      `booked_passes`, `listening_now`, `transports`) with their empty values, so the shape does not
      depend on which participants are registered.

  `impacts` (a kind's `runtime_impact/3`, a derived kind's `finalize/3`) are open: `:none`,
  `:generation`, or a key a participant reacts to in `after_activation/3` (`:contacts`).
  """

  alias Cadence.Management.ActivationParticipants.Contracts.FleetDelta

  @type phase :: :entity | :derived | :holds
  @type id :: String.t()
  @type subject ::
          {:transport | :ground_station | :spacecraft | :scid | :revision,
           [id() | non_neg_integer()]}
  @type on_apply_stage :: :configurations_compiled | :before_activation
  @typedoc "One spacecraft's saved configuration under review; `telemetry` is the catalog's projection."
  @type review :: %{
          spacecraft_id: id(),
          configuration_version: pos_integer(),
          catalog_revision_id: id(),
          document: map(),
          telemetry: map() | nil
        }
  @typedoc "Anything with `capability_instances` and `rules` (a struct or a map)."
  @type contribution :: %{
          required(:capability_instances) => [struct()],
          required(:rules) => [struct()],
          optional(atom()) => term()
        }
  @type after_stage :: :committed | :announced | :converged

  @callback key() :: atom()
  @callback config_kinds() :: [{module(), phase()}]
  @callback assess(id(), id(), FleetDelta.t()) :: %{holds: [map()], refusals: [term()]}
  @callback on_apply(on_apply_stage(), id(), id(), FleetDelta.t(), map()) ::
              :ok | {:ok, term()} | {:error, term()}
  @callback after_activation(id(), id(), applied :: map()) :: :ok | {:error, term()}
  @callback uses(id(), id(), subject(), keyword()) :: %{term() => %{atom() => term()}}
  @callback review_contribution(id(), id(), review()) :: {:ok, contribution()} | {:error, term()}

  @optional_callbacks assess: 3,
                      on_apply: 5,
                      after_activation: 3,
                      uses: 4,
                      review_contribution: 3
end
