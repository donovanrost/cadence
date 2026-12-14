defmodule Cadence.Management.Commanding do
  @moduledoc """
  Management's command authoring and review: who may author, request and review commands, and the
  console capabilities that rule grants (DECISIONS #38, #62). Requests are validated by
  `Cadence.Management.Commanding.RequestValidation`; what Control and the console receive from
  management (the request and approval values, the approved-command handoff, the two-person
  rule, the argument document) is under `Cadence.Management.Commanding.Contracts`.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Management.Commanding.RequestValidation
  alias Cadence.Platform.{Accounts, Missions}
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  @default_fleet_reach_threshold 10

  @doc """
  The group size at which a second operator's GO is required (DECISIONS #31):
  `config :cadence_management, :command_group_fleet_reach_threshold` (default 10).
  """
  @spec fleet_reach_threshold() :: pos_integer()
  def fleet_reach_threshold,
    do:
      Application.get_env(
        :cadence_management,
        :command_group_fleet_reach_threshold,
        @default_fleet_reach_threshold
      )

  @doc """
  Validates one request against the command authoring basis Control hands in (its snapshot and
  `bases_for` function); see `RequestValidation.validate_on_snapshot/4`.
  """
  def validate_request(request, snapshot, bases_for, expected_target \\ nil),
    do: RequestValidation.validate_on_snapshot(request, snapshot, bases_for, expected_target)

  @doc "Reads, once, what validating a group's `requests` needs; see `RequestValidation.prepare/3`."
  def prepare_validation(requests, snapshot, bases_for),
    do: RequestValidation.prepare(requests, snapshot, bases_for)

  @doc "Validates one request of a prepared group; see `RequestValidation.validate_prepared/3`."
  def validate_prepared(request, context, expected_target \\ nil),
    do: RequestValidation.validate_prepared(request, context, expected_target)

  @doc "The fresh scope and mission when the scope's user may author, request or review commands."
  # todo(authz): Cedar should decide who may author and request each command (any mission
  # operator today, DECISIONS #62), e.g. by significance, hazard or target.
  @spec authorize(Scope.t(), binary()) :: {:ok, Scope.t(), map()} | {:error, :unavailable}
  def authorize(%Scope{actor_kind: :user, user: %{user_id: user_id}} = scope, mission_id) do
    with true <- is_binary(scope.organization_id) and scope.mission_id in [nil, mission_id],
         {:ok, _} <- Ids.path_segment(mission_id),
         {:ok, %User{lifecycle_state: :active} = user} <- Accounts.fetch_user(user_id),
         {:ok, membership} <- membership(scope, user),
         fresh =
           Scope.new(%{
             user: user,
             organization_id: scope.organization_id,
             organization_membership: membership,
             admin_mode?: scope.admin_mode?
           }),
         fresh = %{fresh | mission_id: scope.mission_id},
         :ok <- policy(fresh, mission_id),
         {:ok, mission} <- Missions.fetch_mission(fresh.organization_id, mission_id) do
      {:ok, fresh, mission}
    else
      _ -> {:error, :unavailable}
    end
  end

  def authorize(_, _), do: {:error, :unavailable}

  @doc """
  The console capability names (`command.request`, `command.approve`) that
  `scope` holds in its organization, from the same policy `authorize/2`
  enforces (DECISIONS #38). Requesting and reviewing share this one rule today
  (`command.abort` is `GroupAbort.capabilities/1`, DECISIONS #42);
  the two-person rule still forbids approving your own request. If one of them
  moves to its own rule, its name moves with it. The rule needs a mission, so
  for an organization-level answer it's evaluated against the organization's
  missions (held if any passes), as abort's is.
  """
  @spec capabilities(Scope.t()) :: [binary()]
  def capabilities(
        %Scope{actor_kind: :user, user: %User{lifecycle_state: :active}, organization_id: org} =
          scope
      )
      when is_binary(org) do
    missions =
      case scope.mission_id do
        nil -> org |> Missions.list_missions() |> Enum.map(& &1.mission_id)
        mission_id -> [mission_id]
      end

    if Enum.any?(missions, &(policy(scope, &1) == :ok)),
      do: ["command.request", "command.approve"],
      else: []
  end

  def capabilities(%Scope{}), do: []

  # DECISIONS #62: any mission operator may request commands and decide on them (GO, NO-GO,
  # send back), not only organization admins. Self-approval and the two-person rule are enforced
  # separately and don't change.
  # todo(authz): Cedar should decide per action (request, approve, no-go, send back, stage,
  # queue) and per command: significance, hazardous/critical flags, subsystem and target set
  # (e.g. a mission role allowed to request but not approve, or approve only non-hazardous).
  defp policy(scope, mission_id),
    do:
      Policy.authorize(scope, :operate_mission, %{
        organization_id: scope.organization_id,
        mission_id: mission_id
      })

  defp membership(scope, user) do
    case Accounts.fetch_user_membership(user.user_id, scope.organization_id) do
      {:ok, %{lifecycle_state: :active} = membership} ->
        {:ok, membership}

      _ ->
        if Scope.admin_mode?(Scope.new(%{user: user, admin_mode?: scope.admin_mode?})),
          do: {:ok, nil},
          else: {:error, :unavailable}
    end
  end
end
