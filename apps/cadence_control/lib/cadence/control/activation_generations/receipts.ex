defmodule Cadence.Control.ActivationGenerations.Receipts do
  @moduledoc "Durable completion evidence for a mission generation admitted by the runtime."

  import Ecto.Query

  alias Cadence.Control.ActivationGenerations.BindingSetActivationRow
  alias Cadence.Control.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Management.FleetSnapshot
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @doc """
  Records the first successful convergence of the active scoped generation.

  The active pointer is locked for the statement, so a delayed apply cannot record a receipt
  after another activation has taken its place.
  """
  @spec record(BindingSetActivation.t(), DateTime.t()) :: :ok | {:error, term()}
  def record(%BindingSetActivation{organization_id: nil}, _applied_at), do: :ok

  def record(%BindingSetActivation{} = activation, applied_at) do
    sql = """
    WITH active AS (
      SELECT organization_id, mission_id, generation, activation_id, binding_set_id, binding_set_version
      FROM control.mission_active_binding_sets
      WHERE organization_id = $1 AND mission_id = $2 AND activation_id = $3 AND generation = $4
        AND binding_set_id = $5 AND binding_set_version = $6
      FOR SHARE
    ), written AS (
      INSERT INTO control.mission_generation_receipts
        (organization_id, mission_id, generation, activation_id, binding_set_id, binding_set_version, applied_at)
      SELECT organization_id, mission_id, generation, activation_id, binding_set_id, binding_set_version,
             $7::timestamptz AT TIME ZONE 'UTC'
      FROM active
      ON CONFLICT (organization_id, mission_id, generation) DO NOTHING
      RETURNING 1
    )
    SELECT EXISTS(SELECT 1 FROM active), EXISTS(SELECT 1 FROM written)
    """

    params = [
      activation.organization_id,
      activation.mission_id,
      activation.activation_id,
      activation.generation,
      activation.binding_set_id,
      activation.binding_set_version,
      applied_at
    ]

    case Repo.query(sql, params, source: "mission_generation_receipts") do
      {:ok, %{rows: [[true, true]]}} ->
        ScopedReadUpdates.publish(
          :spacecraft_configuration_changed,
          activation.organization_id,
          activation.mission_id
        )

        :ok

      {:ok, %{rows: [[true, false]]}} ->
        :ok

      {:ok, %{rows: [[false, false]]}} ->
        {:error, :spacecraft_configuration_review_stale}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Returns the latest applied activation and its first completion time in this mission."
  @spec latest(binary(), binary()) :: {BindingSetActivation.t(), DateTime.t()} | nil
  def latest(org, mission) do
    from(receipt in "mission_generation_receipts",
      prefix: "control",
      join: activation in BindingSetActivationRow,
      on:
        receipt.activation_id == activation.activation_id and
          receipt.organization_id == activation.organization_id and
          receipt.mission_id == activation.mission_id,
      where: receipt.organization_id == ^org and receipt.mission_id == ^mission,
      order_by: [desc: receipt.generation],
      limit: 1,
      select: {activation, type(receipt.applied_at, :utc_datetime_usec)}
    )
    |> Repo.one()
    |> case do
      {row, applied_at} -> {BindingSetActivationRow.to_domain(row), applied_at}
      nil -> nil
    end
  end

  @doc """
  The generations in force over `[from, to]`, oldest first, as `{applied_at, fleet_sha}`: the one in
  force at `from` (the latest with `applied_at <= from`) and every one applied in `(from, to]`.
  `fleet_sha` is `nil` for a generation that isn't a fleet (no per-craft revisions). One statement
  however many generations. Where two generations share an `applied_at` the later one is in force
  (the same rule as `fleet_sha_at_query/3`), so only it is returned. At most `limit` (the newest
  ones; `truncated?` says the older were dropped).
  """
  @spec timeline(binary(), binary(), DateTime.t(), DateTime.t(), pos_integer()) ::
          {[{DateTime.t(), binary() | nil}], boolean()}
  def timeline(org, mission, %DateTime{} = from, %DateTime{} = to, limit) do
    start =
      from(r in "mission_generation_receipts",
        prefix: "control",
        where:
          r.organization_id == ^org and r.mission_id == ^mission and
            r.applied_at <= type(^from, :utc_datetime_usec),
        order_by: [desc: r.applied_at, desc: r.generation],
        limit: 1,
        select: r.applied_at
      )

    rows =
      from(r in "mission_generation_receipts",
        prefix: "control",
        left_join: a in BindingSetActivationRow,
        on:
          a.activation_id == r.activation_id and a.organization_id == r.organization_id and
            a.mission_id == r.mission_id,
        where: r.organization_id == ^org and r.mission_id == ^mission,
        where: r.applied_at <= type(^to, :utc_datetime_usec),
        where: r.applied_at > type(^from, :utc_datetime_usec) or r.applied_at == subquery(start),
        order_by: [desc: r.applied_at, desc: r.generation],
        limit: ^(limit + 1),
        select: %{
          applied_at: type(r.applied_at, :utc_datetime_usec),
          fleet_sha:
            fragment(
              "CASE WHEN ? #>> '{value,spacecraft_configuration_version}' = '2' AND ? #>> '{value,fleet,mission_id}' = ? THEN ? #>> '{value,fleet,sha256}' END",
              a.metadata,
              a.metadata,
              r.mission_id,
              a.metadata
            )
        }
      )
      |> Repo.all()

    truncated? = length(rows) > limit

    timeline =
      rows
      |> Enum.take(limit)
      |> Enum.uniq_by(& &1.applied_at)
      |> Enum.reverse()
      |> Enum.map(&{&1.applied_at, &1.fleet_sha})

    {timeline, truncated?}
  end

  @doc "The mission-model revision `spacecraft_id` runs at `at`, or nil."
  @spec revision_at(binary(), binary(), binary(), DateTime.t()) :: binary() | nil
  def revision_at(org, mission, spacecraft_id, %DateTime{} = at) do
    org
    |> revision_assignments_at(mission, at)
    |> where([assignment], assignment.spacecraft_id == ^spacecraft_id)
    |> select([assignment], assignment.revision_id)
    |> Repo.one()
  end

  @doc """
  Groups a mission's spacecraft by the effective model revision at `at`. A generation is effective
  from its runtime receipt's completion time, inclusive.
  """
  @spec revisions_at(binary(), binary(), DateTime.t()) :: %{binary() => [binary()]}
  def revisions_at(org, mission, %DateTime{} = at) do
    org
    |> revision_assignments_at(mission, at)
    |> where([assignment], not is_nil(assignment.revision_id))
    |> group_by([assignment], assignment.revision_id)
    |> select([assignment], {
      assignment.revision_id,
      fragment(
        "array_agg(? ORDER BY ? COLLATE \"C\")",
        assignment.spacecraft_id,
        assignment.spacecraft_id
      )
    })
    |> Repo.all()
    |> Map.new()
  end

  defp revision_assignments_at(org, mission, at) do
    fleet_sha = fleet_sha_at_query(org, mission, at)

    org
    |> FleetSnapshot.revision_assignments_query(mission, fleet_sha)
    |> subquery()
  end

  @doc false
  def fleet_sha_at_query(org, mission, %DateTime{} = at) do
    effective =
      from(receipt in "mission_generation_receipts",
        prefix: "control",
        where:
          receipt.organization_id == ^org and receipt.mission_id == ^mission and
            receipt.applied_at <= type(^at, :utc_datetime_usec),
        order_by: [desc: receipt.applied_at, desc: receipt.generation],
        limit: 1,
        select: %{
          organization_id: receipt.organization_id,
          mission_id: receipt.mission_id,
          activation_id: receipt.activation_id
        }
      )

    from(receipt in subquery(effective),
      join: activation in BindingSetActivationRow,
      on:
        activation.activation_id == receipt.activation_id and
          activation.organization_id == receipt.organization_id and
          activation.mission_id == receipt.mission_id,
      where:
        fragment("? #>> '{value,spacecraft_configuration_version}'", activation.metadata) == "2",
      where:
        fragment("? #>> '{value,fleet,mission_id}'", activation.metadata) == receipt.mission_id,
      select: fragment("? #>> '{value,fleet,sha256}'", activation.metadata)
    )
  end
end
