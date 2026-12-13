defmodule Cadence.Management.ContactPlanning.Contracts.PlanningBasis do
  @moduledoc """
  The authored inputs a planner works from, read in one call by
  `Cadence.Management.ContactPlanning.planning_basis/3`: the planning policy version it runs under
  and the requirements it plans for. Management builds it from its requirement and policy stores;
  control holds it and decides what drift means.

  - `policy`: the policy version asked for (the exact pinned one, or the active one), or `nil`.
  - `active_policy`: the identity (`policy_id`, `version`, `content_sha256`) of the version in force
    now, or `nil` when the query did not ask for it.
  - `requirements`: `{requirement, version}` pairs at their current version, in request order. A
    pinned request lists only the pins that are still current.
  - `drift`: what no longer matches the request: `{:policy, :changed}` when the pinned policy is not
    the active one, `{{:requirement, id}, :changed | :missing}` for a pin whose requirement is
    closed, versioned, rewritten or gone. Empty when the basis is exactly what was pinned.
  """

  alias Cadence.Management.ContactPlanning.Contracts.{
    ContactRequirement,
    ContactRequirementVersion
  }

  alias Cadence.Management.PlanningPolicies.Contracts.FleetPlanningPolicyVersion

  @type drift :: {:policy, :changed} | {{:requirement, binary()}, :changed | :missing}

  @type t :: %__MODULE__{
          organization_id: binary(),
          mission_id: binary(),
          policy: FleetPlanningPolicyVersion.t() | nil,
          active_policy:
            %{policy_id: binary(), version: pos_integer(), content_sha256: binary()} | nil,
          requirements: [{ContactRequirement.t(), ContactRequirementVersion.t()}],
          drift: [drift()],
          read_at: DateTime.t()
        }

  defstruct [
    :organization_id,
    :mission_id,
    :policy,
    :active_policy,
    :read_at,
    requirements: [],
    drift: []
  ]

  defmodule Query do
    @moduledoc """
    What to read.

    - `policy`: `:none`, `:active`, or `{:exact, policy_id, version}`.
    - `active_policy`: also read the identity of the active version (with an exact policy this makes
      the basis report `{:policy, :changed}` when they differ).
    - `requirements`: `:none`; `{:pinned, pins}`, where a pin is any map with
      `contact_requirement_id`, `contact_requirement_version` and `input_content_sha256`;
      `{:ids, ids}`; or `{:window, from, until, limit}` for the active requirements overlapping a
      horizon, at most `limit`.
    - `lock`: lock the active policy `FOR SHARE` until the caller's transaction ends.
    """

    @type t :: %__MODULE__{
            policy: :none | :active | {:exact, binary(), pos_integer()},
            active_policy: boolean(),
            requirements:
              :none
              | {:pinned, [map()]}
              | {:ids, [binary()]}
              | {:window, DateTime.t(), DateTime.t(), pos_integer()},
            lock: boolean()
          }

    defstruct policy: :none, active_policy: false, requirements: :none, lock: false
  end
end
