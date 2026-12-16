defmodule Cadence.Reads.ProviderArchiveAttention do
  @moduledoc "One attention item per provider until the last abandoned booking's window ends."

  @behaviour Cadence.Platform.Attention.Contracts.Source

  alias Cadence.Control.Execution
  alias Cadence.Platform.Attention.Contracts.Query
  alias Cadence.Reads.AttentionIssue

  @impl true
  def source, do: "provider_archive"

  @impl true
  def actions, do: []

  @impl true
  def resolved(%Query{} = query, %DateTime{} = since),
    do: resolved_since(query.organization_id, query.mission_id, since, query.now)

  @impl true
  def issues(%Query{} = query),
    do:
      AttentionIssue.build(
        __MODULE__,
        items(query.organization_id, query.mission_id, query.now),
        query
      )

  def items(org, mission, now \\ DateTime.utc_now()) do
    org
    |> Execution.abandoned_provider_groups(mission, now)
    |> Enum.map(fn {provider_id, [first | _rest] = passes} ->
      evidence = first.abandonment
      {:ok, at, _offset} = DateTime.from_iso8601(evidence["recorded_at"])
      name = evidence["provider_name"]

      %{
        id: provider_id,
        source: source(),
        conflict: "abandoned_by_archive",
        state: "open",
        title: "Bookings left with archived provider #{name}",
        provider: %{id: provider_id, name: name},
        reservation_count: first.reservation_count,
        passes:
          Enum.map(
            passes,
            &Map.drop(&1, [:abandonment, :provider_id, :reservation_count, :position])
          ),
        raised_at: at
      }
    end)
  end

  @impl true
  def counts(org, mission, now \\ DateTime.utc_now()) do
    %{
      open: Execution.abandoned_provider_count(org, mission, now),
      acknowledged: 0
    }
  end

  @impl true
  def resolved_since(org, mission, since, now \\ DateTime.utc_now()) do
    for {provider_id, expired_at} <-
          Execution.expired_provider_abandonments(org, mission, since, now) do
      %{
        id: provider_id,
        source: source(),
        resolved_by: %{"kind" => "system"},
        action: "expired",
        resolved_at: expired_at
      }
    end
  end
end
